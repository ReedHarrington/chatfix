#!/bin/bash
# Stops ChatFix and removes the app. Your word list and saved messages stay.
launchctl bootout "gui/$UID/local.chatfix" 2>/dev/null
rm -f "$HOME/Library/LaunchAgents/local.chatfix.plist"
for apps in "${CHATFIX_APPS:-/Applications}" "$HOME/Applications"; do rm -rf "$apps/ChatFix.app"; done
echo "ChatFix is removed. Your words are still in ~/Library/Application Support/ChatFix."
echo "You can also take ChatFix off the list in System Settings > Privacy & Security."
