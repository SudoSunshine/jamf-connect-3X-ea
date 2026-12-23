#!/bin/sh
#
# JamfConnect_EA.sh
#
# Author:   Ellie Romero (https://github.com/SudoSunshine)
# Version:  2.7.0
# Updated:  2026-12-18
#
# Extension Attribute: reports Jamf Connect components and Self Service+ across
# legacy (<= 2.45.1) and modern (3.0+) releases.
#
#   JCMB  Jamf Connect Menu Bar (inside SSP 2.0+)
#   JCLW  Jamf Connect Login Window (standalone 3.0+)
#   SSP   Self Service+ (container for JCMB)
#
# Set REPORT_* and SHOW_* in section 1 to control output. See README for full
# documentation and Smart Group examples.
#
# Run:      Jamf Pro Extension Attribute, or: sh JamfConnect_EA.sh
# Requires: macOS. Uses only built-in tools (defaults, launchctl, security, mdfind, stat).
# Parameters: none. Settings are in section 1.
# Output:   One <result> line per reported component, for example:
#           <result>JCMB SSP 2.0.1 (Active)</result>
#
# Exit codes:
#   0  Always. The result is in the output.
################################################################################

# ============================================================================
# 1. Settings
# ============================================================================
# Components to report ("true" or "false")
REPORT_JCMB="true"
REPORT_JCLW="true"
REPORT_SSP="false"

# Output options ("true" or "false")
SHOW_SSP_VERSION="false"  # Append the SSP version to the JCMB line
SHOW_ACTIVE_STATUS="true" # Active/Inactive status (recommended)
SHOW_MULTI_VERSION="true" # Flag additional installed copies (recommended)
SHOW_TIMESTAMPS="false"   # Append plist modification dates

THRESHOLD="2.45.1" # Last combined Jamf Connect release (classic vs. modern)

SSP_BUNDLE_ID="com.jamf.selfserviceplus"
CLASSIC_SS_BUNDLE_ID="com.jamfsoftware.selfservice.mac"

# Default paths. resolve_ssp_paths rewrites the two SSP paths at runtime.
SSP_APP_PLIST="/Applications/Self Service+.app/Contents/Info.plist"
SSP_MB_PLIST="/Applications/Self Service+.app/Contents/MacOS/Jamf Connect.app/Contents/Info.plist"
CLASSIC_SS_PLIST="/Applications/Self Service.app/Contents/Info.plist"
LEGACY_JC_PLIST="/Applications/Jamf Connect.app/Contents/Info.plist"
JCLW_BUNDLE_PLIST="/Library/Security/SecurityAgentPlugins/JamfConnectLogin.bundle/Contents/Info.plist"


# ============================================================================
# 2. Helpers
# ============================================================================
# 2.1 version_gt: return 0 if version V1 is newer than version V2.
# Args: V1 V2.
version_gt() {
  [ -n "$1" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" != "$1" ]
}

# 2.2 get_plist_value: print one key from a plist, or nothing if the file is missing.
# Args: plist path, key.
get_plist_value() {
  [ -f "$1" ] && /usr/bin/defaults read "$1" "$2" 2>/dev/null
}

# 2.3 get_timestamp: print the file's modification date as YYYY-MM-DD, or nothing if the file is
#     missing.
# Args: file path.
get_timestamp() {
  [ -f "$1" ] && stat -f "%Sm" -t "%Y-%m-%d" "$1" 2>/dev/null
}

# 2.4 check_jcmb_active: print the JCMB daemon state: ssp, legacy or none.
# Checks the loaded launchd daemons.
check_jcmb_active() {
  daemons="$(launchctl list 2>/dev/null)"
  if echo "$daemons" | grep -q "com.jamf.connect.daemon.ssp"; then
    echo "ssp"
  elif echo "$daemons" | grep -q "com.jamf.connect.daemon$"; then
    echo "legacy"
  else
    echo "none"
  fi
}

# 2.5 check_jclw_active: print where the Login Window plug-in is registered: bundle, legacy or none.
# Checks the system.login.console authorization right.
check_jclw_active() {
  authdb="$(security authorizationdb read system.login.console 2>/dev/null)"
  if ! echo "$authdb" | grep -qi "JamfConnectLogin"; then
    echo "none"
  elif echo "$authdb" | grep -q "Applications/Jamf Connect" && ! echo "$authdb" | grep -q "SecurityAgentPlugins"; then
    echo "legacy"
  else
    echo "bundle"
  fi
}

# 2.6 find_app_by_bundle_id: print the top-level /Applications path for a bundle ID. Args: bundle
#     ID.
# Spotlight first for speed; scans /Applications directly if Spotlight is off or stale.
find_app_by_bundle_id() {
  bundle_id="$1"
  app="$(/usr/bin/mdfind "kMDItemCFBundleIdentifier == '$bundle_id'" -onlyin /Applications 2>/dev/null |
    grep -E "^/Applications/[^/]+\.app$" | head -n 1)"

  if [ -z "$app" ]; then
    for candidate in /Applications/*.app; do
      if [ "$(get_plist_value "$candidate/Contents/Info.plist" CFBundleIdentifier)" = "$bundle_id" ]; then
        app="$candidate"
        break
      fi
    done
  fi

  [ -n "$app" ] && echo "$app"
}

# 2.7 resolve_ssp_paths: point the Self Service+ paths at the app as it is named on disk.
resolve_ssp_paths() {
  ssp_app="$(find_app_by_bundle_id "$SSP_BUNDLE_ID")"
  if [ -n "$ssp_app" ]; then
    SSP_APP_PLIST="$ssp_app/Contents/Info.plist"
    SSP_MB_PLIST="$ssp_app/Contents/MacOS/Jamf Connect.app/Contents/Info.plist"
  fi
}


# 2.8 classify_jcmb: print SSP or Classic for a JCMB version. Args: version.
classify_jcmb() {
  if version_gt "$1" "$THRESHOLD"; then echo "SSP"; else echo "Classic"; fi
}

# 2.9 classify_jclw: print Stand-alone or Classic for a JCLW version. Args: version.
classify_jclw() {
  if version_gt "$1" "$THRESHOLD"; then echo "Stand-alone"; else echo "Classic"; fi
}


# ============================================================================
# 3. Evaluators
# ============================================================================
# 3.1 get_ssp_version: print the Self Service+ app version, or nothing if it is not installed.
get_ssp_version() {
  get_plist_value "$SSP_APP_PLIST" CFBundleShortVersionString
}

# 3.2 evaluate_jcmb: print the JCMB line. Prefers the copy inside Self Service+, then the legacy
#     app.
evaluate_jcmb() {
  ssp_ver="$(get_plist_value "$SSP_MB_PLIST" CFBundleShortVersionString)"
  legacy_ver="$(get_plist_value "$LEGACY_JC_PLIST" CFBundleShortVersionString)"
  active_daemon=""
  [ "$SHOW_ACTIVE_STATUS" = "true" ] && active_daemon="$(check_jcmb_active)"

  # Prefer the copy embedded in SSP; fall back to the legacy app
  if [ -n "$ssp_ver" ]; then
    jcmb_type="SSP"
    jcmb_ver="$ssp_ver"
    jcmb_plist="$SSP_MB_PLIST"
  elif [ -n "$legacy_ver" ]; then
    jcmb_type="$(classify_jcmb "$legacy_ver")"
    jcmb_ver="$legacy_ver"
    jcmb_plist="$LEGACY_JC_PLIST"
  else
    echo "JCMB None NotInstalled"
    return
  fi

  output="JCMB $jcmb_type $jcmb_ver"

  if [ "$SHOW_SSP_VERSION" = "true" ] && [ "$jcmb_type" = "SSP" ]; then
    ssp_app_ver="$(get_ssp_version)"
    [ -n "$ssp_app_ver" ] && output="$output (Detected in SSP $ssp_app_ver)"
  fi

  if [ "$SHOW_ACTIVE_STATUS" = "true" ]; then
    if { [ -n "$ssp_ver" ] && [ "$active_daemon" = "ssp" ]; } ||
      { [ -z "$ssp_ver" ] && [ "$active_daemon" = "legacy" ]; }; then
      output="$output (Active)"
    else
      output="$output (Inactive)"
    fi
  fi

  if [ "$SHOW_TIMESTAMPS" = "true" ]; then
    timestamp="$(get_timestamp "$jcmb_plist")"
    [ -n "$timestamp" ] && output="$output [$timestamp]"
  fi

  if [ "$SHOW_MULTI_VERSION" = "true" ] && [ -n "$ssp_ver" ] && [ -n "$legacy_ver" ] && [ "$ssp_ver" != "$legacy_ver" ]; then
    output="$output (also found JCMB $(classify_jcmb "$legacy_ver") $legacy_ver"
    if [ "$SHOW_ACTIVE_STATUS" = "true" ]; then
      if [ "$active_daemon" = "legacy" ]; then
        output="$output - Active"
      else
        output="$output - Inactive"
      fi
    fi
    output="$output)"
  fi

  echo "$output"
}

# 3.3 evaluate_jclw: print the JCLW line. Prefers the standalone Login Window plug-in, then the
#     legacy app.
evaluate_jclw() {
  bundle_ver="$(get_plist_value "$JCLW_BUNDLE_PLIST" CFBundleShortVersionString)"
  legacy_ver="$(get_plist_value "$LEGACY_JC_PLIST" CFBundleShortVersionString)"
  active_location=""
  [ "$SHOW_ACTIVE_STATUS" = "true" ] && active_location="$(check_jclw_active)"

  # After 3.0 the legacy app holds JCMB only, so it is a JCLW source only at <= THRESHOLD
  if [ -n "$legacy_ver" ] && version_gt "$legacy_ver" "$THRESHOLD"; then
    legacy_ver=""
  fi

  if [ -n "$bundle_ver" ]; then
    jclw_type="$(classify_jclw "$bundle_ver")"
    jclw_ver="$bundle_ver"
    jclw_plist="$JCLW_BUNDLE_PLIST"
  elif [ -n "$legacy_ver" ]; then
    jclw_type="$(classify_jclw "$legacy_ver")"
    jclw_ver="$legacy_ver"
    jclw_plist="$LEGACY_JC_PLIST"
  else
    echo "JCLW None NotInstalled"
    return
  fi

  output="JCLW $jclw_type $jclw_ver"

  if [ "$SHOW_ACTIVE_STATUS" = "true" ]; then
    if { [ -n "$bundle_ver" ] && [ "$active_location" = "bundle" ]; } ||
      { [ -z "$bundle_ver" ] && [ "$active_location" = "legacy" ]; }; then
      output="$output (Active)"
    else
      output="$output (Inactive)"
    fi
  fi

  if [ "$SHOW_TIMESTAMPS" = "true" ]; then
    timestamp="$(get_timestamp "$jclw_plist")"
    [ -n "$timestamp" ] && output="$output [$timestamp]"
  fi

  if [ "$SHOW_MULTI_VERSION" = "true" ] && [ -n "$bundle_ver" ] && [ -n "$legacy_ver" ] && [ "$bundle_ver" != "$legacy_ver" ]; then
    output="$output (also found JCLW $(classify_jclw "$legacy_ver") $legacy_ver"
    if [ "$SHOW_ACTIVE_STATUS" = "true" ]; then
      if [ "$active_location" = "legacy" ]; then
        output="$output - Active"
      else
        output="$output - Inactive"
      fi
    fi
    output="$output)"
  fi

  echo "$output"
}

# 3.4 evaluate_ssp: print the Self Service+ line, or the classic Self Service line if that is what
#     is installed.
evaluate_ssp() {
  ssp_ver="$(get_ssp_version)"

  # Bundle-ID check: an SSP branded "Self Service.app" would otherwise match this path
  classic_ss_ver=""
  if [ "$(get_plist_value "$CLASSIC_SS_PLIST" CFBundleIdentifier)" = "$CLASSIC_SS_BUNDLE_ID" ]; then
    classic_ss_ver="$(get_plist_value "$CLASSIC_SS_PLIST" CFBundleShortVersionString)"
  fi

  if [ -n "$ssp_ver" ]; then
    output="Self Service+ $ssp_ver"
    if [ "$SHOW_MULTI_VERSION" = "true" ] && [ -n "$classic_ss_ver" ]; then
      output="$output (also found Self Service $classic_ss_ver - classic)"
    fi
    echo "$output"
  elif [ -n "$classic_ss_ver" ]; then
    echo "Self Service $classic_ss_ver (classic)"
  else
    echo "Self Service+ None NotInstalled"
  fi
}


# ============================================================================
# 4. Main
# ============================================================================
# 4.1 append_line: add a line to the output. Args: text.
append_line() {
  if [ -n "$lines" ]; then
    lines="$lines
$1"
  else
    lines="$1"
  fi
}

resolve_ssp_paths

lines=""
[ "$REPORT_SSP" = "true" ] && append_line "$(evaluate_ssp)"
[ "$REPORT_JCMB" = "true" ] && append_line "$(evaluate_jcmb)"
[ "$REPORT_JCLW" = "true" ] && append_line "$(evaluate_jclw)"

if [ -n "$lines" ]; then
  echo "<result>$lines</result>"
else
  echo "<result>No components configured for reporting</result>"
fi
