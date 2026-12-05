ARCHS = arm64
TARGET = iphone:clang:16.5:11.0

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = SoundEffectsInject

SoundEffectsInject_FILES = Inject.m \
    ../shared/SFAvailabilityShim.m \
    ../shared/SFEffectSettings.m \
    ../shared/SFEffectChain.m \
    ../shared/SFTheme.m \
    ../shared/SFVerticalSlider.m \
    ../shared/SFSlider.m \
    ../shared/SFEffectPanel.m \
    ../shared/SFTeslaPanel.m \
    ../shared/SFAdvancedPanel.m \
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
    ../shared/SFAudioQueueProcessor.m \
    ../shared/SFAVPlayerProcessor.m \
    ../shared/SFDouyinProcessor.m \
    ../shared/SFAudioUnitProcessor.m \
    ../shared/fishhook/fishhook.c \
    ../shared/SFEngineInjector.m \
    ../shared/SFGlobalGesture.m \
    ../shared/SFUIKitUtil.m

SoundEffectsInject_FRAMEWORKS = UIKit AVFoundation AudioToolbox MediaToolbox CoreMedia CoreAudio CoreGraphics
SoundEffectsInject_CFLAGS = -fobjc-arc -I../shared
SoundEffectsInject_LDFLAGS = -undefined dynamic_lookup

include $(THEOS_MAKE_PATH)/library.mk
