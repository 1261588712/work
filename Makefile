TWEAK_NAME = KWReply
KWReply_FILES = Tweak.xm KWRule.m KWStore.m KWEngine.m KWSettingVC.m KWSelect.m KWDiag.m KWUI.m KWContactSource.m KWPicker.m KWKeepAlive.m
KWReply_CFLAGS = -fobjc-arc -Wno-everything -Wno-deprecated-declarations
KWReply_FRAMEWORKS = UIKit Foundation AVFoundation

ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:14.0
INSTALL_TARGET_PROCESSES = WeChat

THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk
include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 WeChat || true"
