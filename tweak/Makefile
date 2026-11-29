ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:11.0
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = SoundEffects

SoundEffects_FILES = ../shared/SFAvailabilityShim.m \
    Tweak.xm \
    ../shared/SFEffectSettings.m \
    ../shared/SFEffectPresets.m \
    ../shared/SFEffectChain.m \
    ../shared/SFTheme.m \
    ../shared/SFVerticalSlider.m \
    ../shared/SFEffectPanel.m \
    ../shared/SFEQPanel.m \
    ../shared/SFPitchPanel.m \
    ../shared/SFReverbPanel.m \
    ../shared/SFDelayPanel.m \
    ../shared/SFEffectPresenter.m \
    ../shared/SFEffectsMenu.m \
    ../shared/SFOverlayManager.m \
    ../shared/SFLog.m \
    ../shared/SFAudioQueueProcessor.m \
    ../shared/fishhook/fishhook.c \
    ../shared/SFAuditionEngine.m \
    ../shared/SFEngineInjector.m \
    ../shared/SFFloatingWindow.m \
    ../shared/SFUIKitUtil.m

SoundEffects_FRAMEWORKS = UIKit AVFoundation AudioToolbox CoreAudio CoreGraphics
SoundEffects_CFLAGS = -fobjc-arc -I../shared

include $(THEOS_MAKE_PATH)/tweak.mk
