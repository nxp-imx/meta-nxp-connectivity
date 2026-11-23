CC      ?= cc
CFLAGS  ?= -O2 -Wall -Wextra
CPPFLAGS += -Isrc -Isrc/shared
BIN      = muxd

# Release version. VERSION is a copy of the Zephyr sample VERSION file
# (samples/net/openthread/ble_ot_rcp_mux/VERSION): both sides must carry
# the same release, muxd refuses to start otherwise. The string format is
# the Zephyr APP_VERSION_STRING one: MAJOR.MINOR.PATCHLEVEL[-EXTRAVERSION].
VERSION_FILE ?= VERSION
_vf = $(strip $(shell sed -n 's/^$(1)[[:space:]]*=[[:space:]]*//p' $(VERSION_FILE)))
_EXTRA := $(call _vf,EXTRAVERSION)
APP_VERSION := $(call _vf,VERSION_MAJOR).$(call _vf,VERSION_MINOR).$(call _vf,PATCHLEVEL)$(if $(_EXTRA),-$(_EXTRA))
ifeq ($(call _vf,VERSION_MAJOR),)
$(error cannot read the release version from $(VERSION_FILE))
endif
CPPFLAGS += -DAPP_VERSION=\"$(APP_VERSION)\"
# Numeric release number MAJOR.MINOR.PATCHLEVEL.VERSION_TWEAK. VERSION_TWEAK
# is a build counter, incremented for every delivery (rc or final). The OTA
# anti-downgrade check compares this number only, never EXTRAVERSION.
APP_NUMBER := $(call _vf,VERSION_MAJOR).$(call _vf,VERSION_MINOR).$(call _vf,PATCHLEVEL).$(call _vf,VERSION_TWEAK)

# The SHARED sources are the EXACT SAME C files compiled by the Zephyr
# companion app (samples/net/openthread/ble_ot_rcp_mux). muxd.c is the
# thin wire-up and src/port_linux.c is the Linux OS port; all wire-protocol
# logic lives in src/shared/.
SHARED_SRC = \
	src/shared/uart_mux.c \
	src/shared/hci_bridge.c \
	src/shared/spinel_bridge.c

MUXD_SRC = src/muxd.c src/port_linux.c src/version_check.c $(SHARED_SRC)

# mcxw_isp: put the MCXW72 into ROM ISP (software request on the mux OTA
# channel, or BOOT_CONFIG and RESET_b GPIOs)
# (OTA option 1).
ISP_BIN = mcxw_isp
ISP_SRC = src/mcxw_isp.c src/shared/uart_mux.c

all: $(BIN) $(ISP_BIN)

$(BIN): $(MUXD_SRC) src/version_check.h $(VERSION_FILE)
	$(CC) $(CFLAGS) $(CPPFLAGS) $(LDFLAGS) -o $@ $(MUXD_SRC)

$(ISP_BIN): $(ISP_SRC) $(VERSION_FILE)
	$(CC) $(CFLAGS) $(CPPFLAGS) $(LDFLAGS) -o $@ $(ISP_SRC)

version:
	@echo $(APP_VERSION)

number:
	@echo $(APP_NUMBER)

clean:
	rm -f $(BIN) $(ISP_BIN)

.PHONY: all clean version number
