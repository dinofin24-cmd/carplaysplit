export THEOS_PACKAGE_SCHEME = rootless
export TARGET = iphone:clang:16.5:15.0
export ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = CarPlaySplitPrefs

CarPlaySplitPrefs_FILES = \
	CPSRootListController.mm \
	CPSLogProbeViewerController.mm \
	CPSDockAppPickerController.mm \
	CPSHUDSignsController.mm \
	../src/Common/CPSPreferences.mm \
	../src/Common/CPSQCVNSignRenderer.mm \
	../src/Common/CPSLogger.mm \
	../src/Common/CPSRuntimeInspector.mm
CarPlaySplitPrefs_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore
CarPlaySplitPrefs_PRIVATE_FRAMEWORKS = Preferences
CarPlaySplitPrefs_INSTALL_PATH = /Library/PreferenceBundles
CarPlaySplitPrefs_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -I../src/Common

include $(THEOS_MAKE_PATH)/bundle.mk
