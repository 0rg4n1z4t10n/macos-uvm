#!/bin/bash
# Runs on the host (as root) with the guest's Data volume mounted at $UVM_DATA.
set -euo pipefail
: "${UVM_DATA:?}"
# No Spotlight index on the data volume.
touch "$UVM_DATA/.metadata_never_index"
# Skip first-login prompts that would otherwise start apps.
defaults write "$UVM_DATA/Library/Preferences/com.apple.SetupAssistant.managed" SkipSetupItems -array \
  Accessibility Appearance AppleID AppStore Biometric Diagnostics FileVault iCloudDiagnostics iCloudStorage \
  Intelligence Location Payment Privacy Restore ScreenTime Siri TermsOfAddress TOS TouchIDSetup UpdateCompleted Wallpaper
