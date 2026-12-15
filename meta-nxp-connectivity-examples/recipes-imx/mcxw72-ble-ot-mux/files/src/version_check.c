/*
 * Copyright 2026 NXP
 * SPDX-License-Identifier: Apache-2.0
 *
 * version_check.c - query the MCXW72 application release version on the
 * uart_mux CONTROL channel (0x03) and compare it with the host version.
 *
 * Request payload  : 'V' 'E' 'R' 0x01 <host version, no NUL>
 * Response payload : 'V' 'E' 'R' 0x81 <status> <firmware version, no NUL>
 *   status 0x00: no host version seen, 0x01: match, 0x02: mismatch
 *   (the firmware logs the comparison on its debug console).
 *
 * NBU request      : 'V' 'E' 'R' 0x02
 * NBU response     : 'V' 'E' 'R' 0x82 <status> <NBU version string, no NUL>
 *   status 0x00: expected NBU, 0x01: not available, 0x02: unexpected NBU,
 *   0x03: unexpected NBU, BLE and Thread blocked by the firmware.
 *   A firmware without this command does not answer.
 *
 * The UART is opened, queried and closed here, before the mux port takes
 * it over, so no PTY is created when the versions do not match.
 */

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#include "uart_mux_int.h"
#include "version_check.h"

#define VER_HDR_LEN   4U
#define VER_CMD_QUERY 0x01U
#define VER_CMD_RESP  0x81U
#define VER_CMD_NBU_QUERY 0x02U
#define VER_CMD_NBU_RESP  0x82U

struct ver_ctx {
	int fd;
	int got;
	uint8_t expect;
	int status;
	char *out;
	size_t out_len;
};

static long vc_now_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec * 1000L + ts.tv_nsec / 1000000L;
}

static void vc_sleep_ms(long ms)
{
	struct timespec ts = {.tv_sec = ms / 1000, .tv_nsec = (ms % 1000) * 1000000L};

	nanosleep(&ts, NULL);
}

static speed_t vc_speed(int baud)
{
	switch (baud) {
	case 115200:
		return B115200;
	case 230400:
		return B230400;
	case 460800:
		return B460800;
	case 921600:
		return B921600;
	default:
		return 0;
	}
}

static int vc_write_raw(void *ctx, const uint8_t *buf, size_t len)
{
	struct ver_ctx *v = ctx;

	while (len > 0U) {
		ssize_t w = write(v->fd, buf, len);

		if (w < 0) {
			if (errno == EINTR || errno == EAGAIN) {
				continue;
			}
			return -1;
		}
		buf += w;
		len -= (size_t)w;
	}
	return 0;
}

static void vc_deliver(void *ctx, uint8_t channel, const uint8_t *payload, size_t len)
{
	struct ver_ctx *v = ctx;
	size_t n;

	if (channel != UART_MUX_CH_CONTROL || len < VER_HDR_LEN + 1U ||
	    payload[0] != 'V' || payload[1] != 'E' || payload[2] != 'R' ||
	    payload[3] != v->expect) {
		return;
	}
	v->status = payload[VER_HDR_LEN];
	n = len - VER_HDR_LEN - 1U;
	if (n >= v->out_len) {
		n = v->out_len - 1U;
	}
	memcpy(v->out, &payload[VER_HDR_LEN + 1U], n);
	v->out[n] = '\0';
	v->got = 1;
}

/*
 * Open dev, send req on the CONTROL channel up to tries times and wait for a
 * 'V' 'E' 'R' <expect> answer, then close dev.
 */
static int vc_exchange(const char *dev, int baud, int rtscts, const uint8_t *req,
		       size_t req_len, uint8_t expect, char *out, size_t out_len,
		       int *fw_status, int tries, long timeout_ms)
{
	struct ver_ctx v = {.fd = -1, .got = 0, .expect = expect, .status = -1,
			    .out = out, .out_len = out_len};
	const struct uart_mux_io io = {
		.write_raw = vc_write_raw,
		.deliver = vc_deliver,
		.lock = NULL,
		.unlock = NULL,
		.log = NULL,
		.ctx = &v,
	};
	struct uart_mux core;
	struct termios tio;
	speed_t sp = vc_speed(baud);
	int rc = -1;

	if (out == NULL || out_len == 0U) {
		return -1;
	}
	out[0] = '\0';
	if (sp == 0) {
		fprintf(stderr, "[muxd] version: unsupported baud %d\n", baud);
		return -1;
	}

	v.fd = open(dev, O_RDWR | O_NOCTTY | O_NONBLOCK);
	if (v.fd < 0) {
		perror(dev);
		return -1;
	}
	if (tcgetattr(v.fd, &tio) < 0) {
		perror("tcgetattr");
		goto out;
	}
	cfmakeraw(&tio);
	cfsetispeed(&tio, sp);
	cfsetospeed(&tio, sp);
	tio.c_cflag |= CLOCAL | CREAD;
	tio.c_cflag &= ~(HUPCL | CRTSCTS);
	if (rtscts != 0) {
		tio.c_cflag |= CRTSCTS;
	}
	tio.c_cc[VMIN] = 0;
	tio.c_cc[VTIME] = 0;
	if (tcsetattr(v.fd, TCSANOW, &tio) < 0) {
		perror("tcsetattr");
		goto out;
	}
	tcflush(v.fd, TCIOFLUSH);
	uart_mux_init(&core, &io);

	for (int t = 0; t < tries && v.got == 0; t++) {
		long end;

		if (uart_mux_send(&core, UART_MUX_CH_CONTROL, req, req_len) != 0) {
			fprintf(stderr, "[muxd] version: send failed\n");
			goto out;
		}
		tcdrain(v.fd);
		end = vc_now_ms() + timeout_ms;
		while (vc_now_ms() < end && v.got == 0) {
			uint8_t rx[256];
			ssize_t n = read(v.fd, rx, sizeof(rx));

			if (n > 0) {
				uart_mux_rx_bytes(&core, rx, (size_t)n);
			} else {
				vc_sleep_ms(5);
			}
		}
	}
	rc = (v.got != 0) ? 0 : -1;
	if (fw_status != NULL) {
		*fw_status = v.status;
	}

out:
	close(v.fd);
	return rc;
}

int version_query(const char *dev, int baud, int rtscts, char *out, size_t out_len,
		  int *fw_status, int tries, long timeout_ms)
{
	static const char host_ver[] = APP_VERSION;
	uint8_t req[VER_HDR_LEN + sizeof(host_ver) - 1U];

	req[0] = 'V';
	req[1] = 'E';
	req[2] = 'R';
	req[3] = VER_CMD_QUERY;
	memcpy(&req[VER_HDR_LEN], host_ver, sizeof(host_ver) - 1U);
	return vc_exchange(dev, baud, rtscts, req, sizeof(req), VER_CMD_RESP, out, out_len,
			   fw_status, tries, timeout_ms);
}

int nbu_version_query(const char *dev, int baud, int rtscts, char *out, size_t out_len,
		      int tries, long timeout_ms)
{
	static const uint8_t req[VER_HDR_LEN] = {'V', 'E', 'R', VER_CMD_NBU_QUERY};
	int status = -1;

	if (vc_exchange(dev, baud, rtscts, req, sizeof(req), VER_CMD_NBU_RESP, out, out_len,
			&status, tries, timeout_ms) != 0) {
		return -1;
	}
	return status;
}
