ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:11.0
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = SoundEffects

SoundEffects_FILES = ../shared/SFAvailabilityShim.m \
    Tweak.xm \
    ../shared/SFEffectSettings.m \
    ../shared/SFEffectChain.m \
    ../shared/SFTheme.m \
    ../shared/SFVerticalSlider.m \
    ../shared/SFEffectPanel.m \
    ../shared/SFTeslaPanel.m \
    ../shared/SFEffectPresenter.m \
    ../shared/SFEffectsMenu.m \
    ../shared/SFMeterView.m \
    ../shared/SFMeterHUD.m \
    ../shared/SFColorSlider.m \
    ../shared/SFEQCurveView.m \
    ../shared/SFContactCard.m \
    ../shared/SFLicense.m \
    ../shared/SFHelp.m \
    ../shared/SFOverlayManager.m \
    ../shared/SFLog.m \
    ../shared/SFEngineInjector.m \
    ../shared/SFFloatingWindow.m \
    ../shared/SFUIKitUtil.m

SoundEffects_FRAMEWORKS = UIKit AVFoundation AudioToolbox CoreAudio CoreGraphics
SoundEffects_CFLAGS = -fobjc-arc -I../shared

include $(THEOS_MAKE_PATH)/tweak.mk
