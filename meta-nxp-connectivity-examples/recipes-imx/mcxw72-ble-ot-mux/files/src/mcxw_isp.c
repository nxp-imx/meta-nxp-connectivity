/*
 * Copyright 2026 NXP
 * SPDX-License-Identifier: Apache-2.0
 *
 * mcxw_isp - put the MCXW72 into ROM ISP mode, or back to the application,
 * from the i.MX93 host (OTA option 1). muxd, btattach and otbr-agent must be
 * stopped first.
 *
 * Wiring: i.MX93 GPIO -> MCXW72 PTA4 (BOOT_CONFIG, driven push-pull),
 *         i.MX93 GPIO -> MCXW72 PTD0 (RESET_b, driven open drain),
 *         mux UART LPUART1 on PTC2/PTC3 (ROM ISP pins).
 * Works whatever the MCXW72 firmware state (empty, hung or corrupted).
 *
 *   Enter : BOOT_CONFIG high, RESET_b pulse low, ROM samples PTA4 high: ISP.
 *           Then the ROM ping (0x5A 0xA6) is sent until the ping response
 *           (0x5A 0xA7) arrives, and BOOT_CONFIG goes back low.
 *   Exit  : BOOT_CONFIG low, RESET_b pulse low: the application boots.
 *
 * After entering ISP, rblhost is run on the same tty, for example:
 *   rblhost -p /dev/ttyLP4,115200 -- receive-sb-file nbu.sb3
 *   rblhost -p /dev/ttyLP4,115200 -- reset
 * BOOT_CONFIG is already low, so the ROM reset boots the application.
 * --exit is the hardware fallback when the ROM does not answer.
 *
 * Methods (--method):
 *   sw   : software entry. An "enter ISP" frame ('I' 'S' 'P' 0x01) is sent
 *          on the uart_mux OTA channel (0x05) at the mux baud rate. The
 *          application answers 'I' 'S' 'P' 0x81 and calls the ROM API
 *          runBootloader(): the device resets into the ROM ISP. No GPIO.
 *   pin  : BOOT_CONFIG + RESET_b, works whatever the firmware state.
 *   auto : sw first, then pin if the ROM does not answer (needs the GPIOs).
 * Default: pin when --boot-gpio and --reset-gpio are given, else sw.
 *
 * GPIO syntax: <gpiochip>:<line>. On the FRDM-IMX93, GPIO2 is gpiochip0:
 * gpiochip0:5 (BOOT_CONFIG) and gpiochip0:6 (RESET_b).
 * The Linux GPIO character device (uAPI v1) is used, no
 * libgpiod dependency.
 */

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/gpio.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#include "uart_mux_int.h"

/* RESET_b low time and ROM boot time after release. */
#define RESET_PULSE_MS 20L
#define RESET_BOOT_MS  50L

static int verbose;

/* ---------------------------------------------------------------------
 * GPIO
 * --------------------------------------------------------------------- */
struct gpio_out {
	int fd; /* line handle fd, -1 when unused */
};

static int gpio_request(struct gpio_out *g, const char *spec, int open_drain,
			int initial, const char *label)
{
	char chip[64];
	char path[80];
	const char *colon = strrchr(spec, ':');
	struct gpiohandle_request req;
	int cfd;
	long line;

	g->fd = -1;
	if (colon == NULL || (size_t)(colon - spec) >= sizeof(chip)) {
		fprintf(stderr, "bad GPIO spec '%s' (expected chip:line)\n", spec);
		return -1;
	}
	memcpy(chip, spec, (size_t)(colon - spec));
	chip[colon - spec] = '\0';
	line = strtol(colon + 1, NULL, 0);
	if (line < 0) {
		fprintf(stderr, "bad GPIO line in '%s'\n", spec);
		return -1;
	}
	if (strncmp(chip, "/dev/", 5) == 0) {
		snprintf(path, sizeof(path), "%s", chip);
	} else {
		snprintf(path, sizeof(path), "/dev/%s", chip);
	}

	cfd = open(path, O_RDWR | O_CLOEXEC);
	if (cfd < 0) {
		perror(path);
		return -1;
	}

	memset(&req, 0, sizeof(req));
	req.lineoffsets[0] = (uint32_t)line;
	req.lines = 1;
	req.flags = GPIOHANDLE_REQUEST_OUTPUT;
	if (open_drain != 0) {
		req.flags |= GPIOHANDLE_REQUEST_OPEN_DRAIN;
	}
	req.default_values[0] = (uint8_t)initial;
	snprintf(req.consumer_label, sizeof(req.consumer_label), "%s", label);

	if (ioctl(cfd, GPIO_GET_LINEHANDLE_IOCTL, &req) < 0) {
		perror("GPIO_GET_LINEHANDLE_IOCTL");
		close(cfd);
		return -1;
	}
	close(cfd);
	g->fd = req.fd;
	return 0;
}

static int gpio_set(struct gpio_out *g, int value)
{
	struct gpiohandle_data d;

	memset(&d, 0, sizeof(d));
	d.values[0] = (uint8_t)value;
	if (ioctl(g->fd, GPIOHANDLE_SET_LINE_VALUES_IOCTL, &d) < 0) {
		perror("GPIOHANDLE_SET_LINE_VALUES_IOCTL");
		return -1;
	}
	return 0;
}

static void gpio_release(struct gpio_out *g)
{
	if (g->fd >= 0) {
		close(g->fd);
		g->fd = -1;
	}
}

/* ---------------------------------------------------------------------
 * UART
 * --------------------------------------------------------------------- */
static speed_t baud_to_speed(int baud)
{
	switch (baud) {
	case 9600:
		return B9600;
	case 19200:
		return B19200;
	case 38400:
		return B38400;
	case 57600:
		return B57600;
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

/* Raw 8N1. The ROM does not use RTS/CTS, the mux application does. */
static int uart_config(int fd, int baud, int rtscts)
{
	struct termios tio;
	speed_t sp = baud_to_speed(baud);

	if (sp == 0) {
		fprintf(stderr, "unsupported baud %d\n", baud);
		return -1;
	}
	if (tcgetattr(fd, &tio) < 0) {
		perror("tcgetattr");
		return -1;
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
	if (tcsetattr(fd, TCSANOW, &tio) < 0) {
		perror("tcsetattr");
		return -1;
	}
	return 0;
}

static int write_all(int fd, const uint8_t *buf, size_t len)
{
	while (len > 0U) {
		ssize_t w = write(fd, buf, len);

		if (w < 0) {
			if (errno == EINTR || errno == EAGAIN) {
				continue;
			}
			perror("write");
			return -1;
		}
		buf += w;
		len -= (size_t)w;
	}
	return 0;
}

static void sleep_ms(long ms)
{
	struct timespec ts = {.tv_sec = ms / 1000, .tv_nsec = (ms % 1000) * 1000000L};

	nanosleep(&ts, NULL);
}

static long now_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec * 1000L + ts.tv_nsec / 1000000L;
}

/* ROM ping: 0x5A 0xA6. Response starts with 0x5A 0xA7. */
static int rom_ping(int fd, long timeout_ms)
{
	static const uint8_t ping[] = {0x5AU, 0xA6U};
	long end = now_ms() + timeout_ms;

	tcflush(fd, TCIOFLUSH);
	while (now_ms() < end) {
		uint8_t rx[16];
		long t0;
		int prev = -1;

		if (write_all(fd, ping, sizeof(ping)) != 0) {
			return -1;
		}
		t0 = now_ms();
		while (now_ms() - t0 < 100L) {
			ssize_t n = read(fd, rx, sizeof(rx));

			if (verbose != 0 && n > 0) {
				fprintf(stderr, "[mcxw_isp] rx:");
				for (ssize_t j = 0; j < n; j++) {
					fprintf(stderr, " %02x", rx[j]);
				}
				fprintf(stderr, "\n");
			}
			for (ssize_t i = 0; i < n; i++) {
				if (prev == 0x5A && rx[i] == 0xA7U) {
					return 0;
				}
				prev = rx[i];
			}
			if (n <= 0) {
				sleep_ms(5);
			}
		}
	}
	return -1;
}

/* ---------------------------------------------------------------------
 * Software entry: "enter ISP" command on the uart_mux OTA channel
 * --------------------------------------------------------------------- */
#define ISP_CMD_ENTER 0x01U
#define ISP_CMD_ACK   0x81U

struct mux_ctx {
	int fd;
	int acked;
};

static int mux_write_raw(void *ctx, const uint8_t *buf, size_t len)
{
	struct mux_ctx *m = ctx;

	return write_all(m->fd, buf, len);
}

static void mux_deliver(void *ctx, uint8_t channel, const uint8_t *payload, size_t len)
{
	struct mux_ctx *m = ctx;

	if (channel == UART_MUX_CH_OTA && len == 4U && payload[0] == 'I' &&
	    payload[1] == 'S' && payload[2] == 'P' && payload[3] == ISP_CMD_ACK) {
		m->acked = 1;
	}
}

/*
 * Send the command at the mux baud rate with RTS/CTS, wait for the ACK
 * (informative only: the frame may be lost if the tty was not drained),
 * then switch the tty to the ROM ISP settings.
 */
static int isp_enter_sw(int fd, int mux_baud, int mux_rtscts, int isp_baud,
			long delay_ms, long timeout_ms)
{
	static const uint8_t cmd[4] = {'I', 'S', 'P', ISP_CMD_ENTER};
	struct mux_ctx m = {.fd = fd, .acked = 0};
	const struct uart_mux_io io = {
		.write_raw = mux_write_raw,
		.deliver = mux_deliver,
		.lock = NULL,
		.unlock = NULL,
		.log = NULL,
		.ctx = &m,
	};
	struct uart_mux core;
	long end;

	if (uart_config(fd, mux_baud, mux_rtscts) != 0) {
		return -1;
	}
	tcflush(fd, TCIOFLUSH);
	uart_mux_init(&core, &io);

	fprintf(stderr, "[mcxw_isp] sw: sending ISP request on mux channel 0x%02x at %d baud\n",
		UART_MUX_CH_OTA, mux_baud);
	if (uart_mux_send(&core, UART_MUX_CH_OTA, cmd, sizeof(cmd)) != 0) {
		fprintf(stderr, "[mcxw_isp] sw: send failed\n");
		return -1;
	}
	tcdrain(fd);

	end = now_ms() + 500L;
	while (now_ms() < end && m.acked == 0) {
		uint8_t rx[256];
		ssize_t n = read(fd, rx, sizeof(rx));

		if (n > 0) {
			uart_mux_rx_bytes(&core, rx, (size_t)n);
		} else {
			sleep_ms(5);
		}
	}
	fprintf(stderr, "[mcxw_isp] sw: %s\n",
		(m.acked != 0) ? "ACK received" : "no ACK (continuing, checking the ROM)");

	/* Application ACK delay (50 ms) + ROM reset and boot. */
	sleep_ms(delay_ms);
	if (uart_config(fd, isp_baud, 0) != 0) {
		return -1;
	}
	return rom_ping(fd, timeout_ms);
}

/* ---------------------------------------------------------------------
 * Pin entry / exit: BOOT_CONFIG + RESET_b
 * --------------------------------------------------------------------- */
static int isp_pin_reset(int fd, const char *boot_spec, const char *reset_spec,
			 int to_isp, int isp_baud, long timeout_ms)
{
	struct gpio_out boot = {.fd = -1};
	struct gpio_out rst = {.fd = -1};
	int rc = -1;

	/* BOOT_CONFIG push-pull low, RESET_b open drain released. */
	if (gpio_request(&boot, boot_spec, 0, 0, "mcxw_boot_config") != 0 ||
	    gpio_request(&rst, reset_spec, 1, 1, "mcxw_reset_b") != 0) {
		goto out;
	}
	if (uart_config(fd, isp_baud, 0) != 0) {
		goto out;
	}

	/* BOOT_CONFIG level, then RESET_b pulse: the ROM samples PTA4. */
	if (gpio_set(&boot, to_isp) != 0 || gpio_set(&rst, 0) != 0) {
		goto out;
	}
	sleep_ms(RESET_PULSE_MS);
	if (gpio_set(&rst, 1) != 0) {
		goto out;
	}
	sleep_ms(RESET_BOOT_MS);

	if (to_isp == 0) {
		fprintf(stderr, "[mcxw_isp] RESET_b pulse with BOOT_CONFIG low: application boots\n");
		rc = 0;
		goto out;
	}

	fprintf(stderr, "[mcxw_isp] pin: RESET_b pulse with BOOT_CONFIG high, waiting for the ROM\n");
	rc = rom_ping(fd, timeout_ms);

	/* PTA4 is only sampled at reset: BOOT_CONFIG can go back low now. */
	(void)gpio_set(&boot, 0);

out:
	gpio_release(&boot);
	gpio_release(&rst);
	return rc;
}

/* ---------------------------------------------------------------------
 * main
 * --------------------------------------------------------------------- */
enum isp_method {
	METHOD_DEFAULT,
	METHOD_AUTO,
	METHOD_SW,
	METHOD_PIN,
};

static void usage(const char *p)
{
	fprintf(stderr,
		"Usage: %s --uart <dev> [--method auto|sw|pin] [options]\n"
		"  --uart <dev>        mux UART to the MCXW72 (e.g. /dev/ttyLP4)\n"
		"  --method M          sw  : ISP request to the application (no GPIO)\n"
		"                      pin : BOOT_CONFIG + RESET_b\n"
		"                      auto: sw, then pin if the ROM does not answer\n"
		"                      default: pin if the GPIOs are given, else sw\n"
		"  --boot-gpio <c:l>   i.MX93 GPIO to MCXW72 PTA4 BOOT_CONFIG\n"
		"  --reset-gpio <c:l>  i.MX93 GPIO to MCXW72 PTD0 RESET_b (open drain)\n"
		"  --exit              leave ISP and boot the application (pin, needs GPIOs)\n"
		"  --mux-baud N        application mux baud rate (default 921600)\n"
		"  --no-flow           application mux without RTS/CTS\n"
		"  --isp-baud N        ROM ISP baud rate (default 115200, max 230400)\n"
		"  --timeout-ms N      ROM ping timeout (default 3000)\n"
		"  --sw-delay-ms N     delay between the ISP request and the ROM ping (default 1500)\n"
		"  -v                  dump the bytes received during the ROM ping\n"
		"  --version           print the release version and exit\n"
		"Stop muxd, btattach and otbr-agent before running.\n", p);
}

int main(int argc, char **argv)
{
	const char *dev = NULL;
	const char *boot_spec = NULL;
	const char *reset_spec = NULL;
	enum isp_method method = METHOD_DEFAULT;
	int mux_baud = 921600;
	int mux_rtscts = 1;
	int isp_baud = 115200;
	long timeout_ms = 3000;
	long sw_delay_ms = 1500;
	int do_exit = 0;
	int have_gpio;
	int rc = 1;
	int fd;

	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--uart") && i + 1 < argc) {
			dev = argv[++i];
		} else if (!strcmp(argv[i], "--method") && i + 1 < argc) {
			const char *m = argv[++i];

			if (!strcmp(m, "auto")) {
				method = METHOD_AUTO;
			} else if (!strcmp(m, "sw")) {
				method = METHOD_SW;
			} else if (!strcmp(m, "pin")) {
				method = METHOD_PIN;
			} else {
				usage(argv[0]);
				return 2;
			}
		} else if (!strcmp(argv[i], "--boot-gpio") && i + 1 < argc) {
			boot_spec = argv[++i];
		} else if (!strcmp(argv[i], "--reset-gpio") && i + 1 < argc) {
			reset_spec = argv[++i];
		} else if (!strcmp(argv[i], "--mux-baud") && i + 1 < argc) {
			mux_baud = atoi(argv[++i]);
		} else if (!strcmp(argv[i], "--no-flow")) {
			mux_rtscts = 0;
		} else if (!strcmp(argv[i], "--isp-baud") && i + 1 < argc) {
			isp_baud = atoi(argv[++i]);
		} else if (!strcmp(argv[i], "--timeout-ms") && i + 1 < argc) {
			timeout_ms = atol(argv[++i]);
		} else if (!strcmp(argv[i], "--sw-delay-ms") && i + 1 < argc) {
			sw_delay_ms = atol(argv[++i]);
		} else if (!strcmp(argv[i], "-v")) {
			verbose = 1;
		} else if (!strcmp(argv[i], "--exit")) {
			do_exit = 1;
		} else if (!strcmp(argv[i], "--version")) {
			printf("%s\n", APP_VERSION);
			return 0;
		} else {
			usage(argv[0]);
			return 2;
		}
	}

	have_gpio = (boot_spec != NULL && reset_spec != NULL) ? 1 : 0;
	if (method == METHOD_DEFAULT) {
		/* GPIOs given: pin method. No GPIO: software request. */
		method = (have_gpio != 0) ? METHOD_PIN : METHOD_SW;
	}
	if (dev == NULL) {
		fprintf(stderr, "[mcxw_isp] --uart is required\n");
		usage(argv[0]);
		return 2;
	}
	if ((method == METHOD_PIN || method == METHOD_AUTO || do_exit != 0) && have_gpio == 0) {
		fprintf(stderr, "[mcxw_isp] --method pin, --method auto and --exit need "
			"--boot-gpio and --reset-gpio\n");
		return 2;
	}

	fd = open(dev, O_RDWR | O_NOCTTY | O_NONBLOCK);
	if (fd < 0) {
		perror(dev);
		return 1;
	}

	if (do_exit != 0) {
		rc = (isp_pin_reset(fd, boot_spec, reset_spec, 0, isp_baud, timeout_ms) == 0) ? 0 : 1;
		goto out;
	}

	if (method != METHOD_PIN) {
		if (isp_enter_sw(fd, mux_baud, mux_rtscts, isp_baud, sw_delay_ms, timeout_ms) == 0) {
			fprintf(stderr, "[mcxw_isp] MCXW72 in ROM ISP (software entry)\n");
			rc = 0;
			goto done;
		}
		fprintf(stderr, "[mcxw_isp] sw: no answer from the ROM ISP\n");
		if (method == METHOD_SW || have_gpio == 0) {
			goto out;
		}
		fprintf(stderr, "[mcxw_isp] falling back to BOOT_CONFIG + RESET_b\n");
	}

	if (isp_pin_reset(fd, boot_spec, reset_spec, 1, isp_baud, timeout_ms) != 0) {
		fprintf(stderr, "[mcxw_isp] pin: no answer from the ROM ISP\n");
		goto out;
	}
	fprintf(stderr, "[mcxw_isp] MCXW72 in ROM ISP (BOOT_CONFIG pin)\n");
	rc = 0;

done:
	fprintf(stderr, "[mcxw_isp] Next: rblhost -p %s,%d -- ...\n", dev, isp_baud);
out:
	close(fd);
	return rc;
}
