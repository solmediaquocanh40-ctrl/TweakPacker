TARGET := iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = TweakPacker
TOOL_NAME = tweakpacker-helper

TweakPacker_FILES = main.m TPAppDelegate.m TPLog.m TPDpkg.m TPDebBuilder.m TPDebReader.m TPBackupManager.m TPRestoreManager.m TPProgressHUD.m TPTheme.m TPInjectMap.m TPPackageListViewController.m TPAppTweakViewController.m TPDetailViewController.m TPFileListViewController.m TPBackupListViewController.m TPBackupItemViewController.m TPCompareViewController.m TPHistoryViewController.m TPSettingsViewController.m TPScheme.m TPHelperClient.m TPArchive.m TPConvert.m TPCheck.m TPBackupOptionsViewController.m TPCheckViewController.m TPImportViewController.m TPRepo.m TPFastCore.cpp Sources/TweakPackerSwift/TPSwiftGlassView.swift ADLog/ADLog.m
TweakPacker_FRAMEWORKS = UIKit Foundation PhotosUI UniformTypeIdentifiers UserNotifications
TweakPacker_LIBRARIES = z c++
TweakPacker_CFLAGS = -fobjc-arc
TweakPacker_CXXFLAGS = -std=c++17
TweakPacker_SWIFTFLAGS = -ISources/TweakPackerC/include
TweakPacker_CODESIGN_FLAGS = -Sentitlements.plist

tweakpacker-helper_FILES = helper/main.m
tweakpacker-helper_FRAMEWORKS = Foundation
tweakpacker-helper_CFLAGS = -fobjc-arc
tweakpacker-helper_CODESIGN_FLAGS = -Shelper/entitlements.plist
tweakpacker-helper_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/application.mk
include $(THEOS_MAKE_PATH)/tool.mk
