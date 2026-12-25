ARCHS = armv7
TARGET = iphone:clang:9.3:8.0
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TOOL_NAME = ipadvoiced
ipadvoiced_FILES = daemon/main.m daemon/VoiceRecorderService.m daemon/LocalHttpServer.m
ipadvoiced_INSTALL_PATH = /usr/libexec
ipadvoiced_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
ipadvoiced_FRAMEWORKS = Foundation AVFoundation CoreAudio
ipadvoiced_LDFLAGS = -lc++abi
ipadvoiced_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/tool.mk

TWEAK_NAME = VoiceKey9
VoiceKey9_FILES = tweak/Tweak.xm
VoiceKey9_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
VoiceKey9_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
VoiceKey9_LDFLAGS = -lc++abi

include $(THEOS_MAKE_PATH)/tweak.mk
