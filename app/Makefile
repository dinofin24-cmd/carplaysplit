export THEOS_PACKAGE_SCHEME = rootless
export TARGET = iphone:clang:16.5:15.0
export ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = CarPlaySplit

CarPlaySplit_FILES = \
	main.mm \
	CPSAppDelegate.mm \
	CPSAppTheme.mm \
	CPSAppModals.mm \
	CPSTabControllers.mm \
	../src/Common/CPSPreferences.mm \
	../src/Common/CPSLunarCalendar.mm \
	../src/Common/CPSQCVNSignRenderer.mm \
	../src/Common/CPSLogger.mm \
	../src/Common/CPSRuntimeInspector.mm

CarPlaySplit_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore
CarPlaySplit_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -I../src/Common
CarPlaySplit_CODESIGN_FLAGS = -Sentitlements.plist
CarPlaySplit_INSTALL_PATH = /Applications

include $(THEOS_MAKE_PATH)/application.mk
