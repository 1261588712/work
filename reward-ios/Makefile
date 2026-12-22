TARGET := iphone:clang:latest:12.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES = Player

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = RewardBypass

RewardBypass_FILES = RewardBypass.m
RewardBypass_CFLAGS = -fobjc-arc
RewardBypass_FRAMEWORKS = Foundation UIKit
RewardBypass_LDFLAGS = -install_name @executable_path/Frameworks/RewardBypass.dylib

include $(THEOS_MAKE_PATH)/library.mk
