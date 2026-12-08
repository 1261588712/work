# 只编 arm64：arm64e 设备可直接运行 arm64 代码。
# 原插件 siwenjiajia.dylib 实测是 arm64e 单架构，说明 arm64e 本身可行；
# 这里选 arm64 是保守策略，排除 trampoline/PAC 这一个变量。
ARCHS = arm64
TARGET = iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES = Aweme

# Theos 默认找小写 layout/，Linux 大小写敏感，显式指向大写 Layout/
THEOS_LAYOUT_DIR_NAME = Layout

# rootless 环境（Dopamine / palera1n），安装到 /var/jb
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = sjjlite

# 打点版：主页伪装 hook + 入口 trace（礼物模块不编，设置面板不编）
sjjlite_FILES = Tweak.xm ProfileSpoof.xm PSConfig.m
sjjlite_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable
sjjlite_FRAMEWORKS = UIKit Foundation
sjjlite_PRIVATE_FRAMEWORKS = Preferences

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 Aweme || true"
