# WALegacy background service (jailbreak only): relaunches the app in the background when iOS or the app switcher
# closed it, so notifications keep coming. Built by the GitHub workflow next to the app.
TARGET := iphone:clang:12.4:12.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

TOOL_NAME = walegacyd
walegacyd_FILES = main.c
walegacyd_CFLAGS = -w
walegacyd_FRAMEWORKS = CoreFoundation
walegacyd_INSTALL_PATH = /usr/libexec
walegacyd_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/tool.mk
