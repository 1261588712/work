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

# 这一版只解决「入口」：主页伪装 + 悬浮球 + 设置面板。
# GiftSpoof.xm 暂不编入——它里面有 %hook UIViewController，
# 一旦用户打开礼物开关就会注册，而那正是卡屏的元凶。
# 礼物模块等入口稳定后单独处理（改成非 hook 的注入方式）。
sjjlite_FILES = Tweak.xm ProfileSpoof.xm PSHUD.m PSConfig.m PSSettings.m
sjjlite_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable
sjjlite_FRAMEWORKS = UIKit Foundation
sjjlite_PRIVATE_FRAMEWORKS = Preferences

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 Aweme || true"
