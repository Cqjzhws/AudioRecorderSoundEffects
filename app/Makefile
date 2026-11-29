ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:11.0

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = SoundEffects

SoundEffects_FILES = main.m \
    SFAppDelegate.m \
    SFViewController.m \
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
    ../shared/SFUIKitUtil.m

SoundEffects_FRAMEWORKS = UIKit AVFoundation AudioToolbox CoreAudio CoreGraphics
SoundEffects_CFLAGS = -fobjc-arc -I../shared
SoundEffects_RESOURCE_DIRS = Resources
SoundEffects_RESOURCE_FILES = Resources/Sounds/AR_Beep.caf Resources/Sounds/notif.caf Resources/Sounds/warning.caf

include $(THEOS_MAKE_PATH)/application.mk
