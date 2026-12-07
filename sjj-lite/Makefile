ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES = Aweme

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = sjjlite

sjjlite_FILES = Tweak.xm ProfileSpoof.xm GiftSpoof.xm PSConfig.m PSSettings.m
sjjlite_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable
sjjlite_FRAMEWORKS = UIKit Foundation
sjjlite_PRIVATE_FRAMEWORKS = Preferences

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 Aweme || true"
