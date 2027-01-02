export THEOS_PACKAGE_SCHEME = rootless
export TARGET = iphone:clang:16.5:15.0
export ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = CarPlaySplitSB CarPlaySplitCarPlay CarPlaySplitClient

CarPlaySplitSB_FILES = \
	src/Common/CPSLogger.mm \
	src/Common/CPSPreferences.mm \
	src/Common/CPSRuntimeInspector.mm \
	src/Common/CPSLunarCalendar.mm \
	src/Common/CPSQCVNSignRenderer.mm \
	src/SpringBoard/CPSIPCBridge.mm \
	src/SpringBoard/CPSDisplayHelper.mm \
	src/SpringBoard/CPSSceneHost.mm \
	src/SpringBoard/CPSPaneController.mm \
	src/SpringBoard/CPSCinemaControlBarView.mm \
	src/SpringBoard/CPSOnCarKeyboardView.mm \
	src/SpringBoard/CPSAppPickerView.mm \
	src/SpringBoard/CPSUnifiedHomeView.mm \
	src/SpringBoard/CPSCustomDockView.mm \
	src/SpringBoard/CPSBentoWidgetCardView.mm \
	src/SpringBoard/CPSStandbyView.mm \
	src/SpringBoard/CPSTrafficHUDView.mm \
	src/SpringBoard/CPSSplitRootWindow.mm \
	src/SpringBoard/CPSSplitManager.mm \
	src/SpringBoard/CarPlaySplitSB.x
CarPlaySplitSB_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Isrc/Common -Isrc/SpringBoard
CarPlaySplitSB_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore ImageIO CoreLocation

CarPlaySplitCarPlay_FILES = \
	src/Common/CPSLogger.mm \
	src/Common/CPSPreferences.mm \
	src/Common/CPSRuntimeInspector.mm \
	src/CarPlay/CarPlaySplitCarPlay.x
CarPlaySplitCarPlay_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Isrc/Common
CarPlaySplitCarPlay_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore

CarPlaySplitClient_FILES = \
	src/Common/CPSLogger.mm \
	src/Common/CPSPreferences.mm \
	src/Client/CPSVietMapParser.mm \
	src/Client/CarPlaySplitClient.x
CarPlaySplitClient_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Isrc/Common -Isrc/Client
CarPlaySplitClient_FRAMEWORKS = Foundation UIKit AVFoundation CoreMedia MediaPlayer CoreLocation QuartzCore UserNotifications

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += app
include $(THEOS_MAKE_PATH)/aggregate.mk

after-install::
	install.exec "sbreload || killall -9 SpringBoard || true"
