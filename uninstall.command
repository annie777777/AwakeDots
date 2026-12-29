#!/bin/bash
set -eu
/usr/bin/osascript <<'APPLESCRIPT'
do shell script "set -eu
test ! -e /var/run/local.awakedots.StayAwake.active
/bin/launchctl bootout system/local.awakedots.StayAwake.guard
/bin/rm -f /Library/LaunchDaemons/local.awakedots.StayAwake.guard.plist /Library/PrivilegedHelperTools/local.awakedots.StayAwake.guard" with administrator privileges
APPLESCRIPT
echo "已卸载合盖助手。"
