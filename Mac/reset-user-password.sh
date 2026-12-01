#!/bin/bash

# This script resets the password of a local user account and requires a change at next login.
# Runs as root (MDM). Mac counterpart of Windows/reset-user-password.ps1.
#
# macOS will not let root alone change the password of a user with a SecureToken
# (almost every real user on Apple Silicon or with FileVault). For those users an
# admin account that also has a SecureToken must authorize the reset.

# !!!SET USERNAME!!!
username=""
# !!!SET PASSWORD!!!
password="changeme"

# Admin account with a SecureToken. Required when the target user has a SecureToken.
# !!!SET ADMIN USERNAME!!!
adminUser="localadmin"
# !!!SET ADMIN PASSWORD!!!
adminPassword=""

adminAccount="localadmin"

# Guard: must run as root
if [ "$(id -u)" -ne 0 ]; then
    echo "This script must run as root."
    exit 1
fi

# Guard: required values must be set
if [ -z "$username" ] || [ -z "$password" ]; then
    echo "Set username and password at the top of the script."
    exit 1
fi

# Guard: never target the admin account or root
if [ "$username" = "$adminAccount" ] || [ "$username" = "root" ]; then
    echo "Refusing to run against the '$username' account."
    exit 1
fi

# Check if the user account exists
if ! dscl . -read "/Users/$username" > /dev/null 2>&1; then
    echo "User account '$username' does not exist."
    exit 1
fi

# Guard: never target system or hidden service accounts
uid=$(dscl . -read "/Users/$username" UniqueID | awk '{print $2}')
if [ -z "$uid" ] || [ "$uid" -lt 500 ]; then
    echo "Refusing to run against '$username' (UID $uid is a system account)."
    exit 1
fi

# Returns 0 if the given user has a SecureToken
has_secure_token() {
    sysadminctl -secureTokenStatus "$1" 2>&1 | grep -q "is ENABLED"
}

# Clear any pending "change at next login" flag from an earlier run.
# While it is set, the password check below fails even when the reset worked.
pwpolicy -u "$username" -setpolicy "newPasswordRequired=0" > /dev/null 2>&1

# Reset the password
if has_secure_token "$username"; then
    echo "'$username' has a SecureToken. An admin with a SecureToken must authorize the reset."

    if [ -z "$adminUser" ] || [ -z "$adminPassword" ]; then
        echo "ERROR: adminUser and adminPassword are not set. Root cannot reset a SecureToken user's password."
        echo "Admins on this Mac with a SecureToken (use one of these as adminUser):"
        found=false
        for member in $(dscl . -read /Groups/admin GroupMembership 2>/dev/null | cut -d' ' -f2-); do
            if [ "$member" != "root" ] && [ "$member" != "$username" ] && has_secure_token "$member"; then
                echo "  $member"
                found=true
            fi
        done
        [ "$found" = false ] && echo "  (none besides '$username')"
        exit 1
    fi
    if ! dscl . -read "/Users/$adminUser" > /dev/null 2>&1; then
        echo "ERROR: admin account '$adminUser' does not exist."
        exit 1
    fi
    if ! has_secure_token "$adminUser"; then
        echo "ERROR: admin account '$adminUser' has no SecureToken, so it cannot authorize the reset."
        echo "Use an admin that does (check with: sysadminctl -secureTokenStatus <user>)."
        exit 1
    fi
    if ! dscl . -authonly "$adminUser" "$adminPassword" > /dev/null 2>&1; then
        echo "ERROR: the password for admin '$adminUser' is wrong."
        exit 1
    fi

    resetOutput=$(sysadminctl -resetPasswordFor "$username" -newPassword "$password" \
        -adminUser "$adminUser" -adminPassword "$adminPassword" 2>&1)
else
    resetOutput=$(dscl . -passwd "/Users/$username" "$password" 2>&1)
fi

# sysadminctl exits 0 even on failure, so verify the new password directly
if ! dscl . -authonly "$username" "$password" > /dev/null 2>&1; then
    echo "Failed to reset the password for '$username'. The new password does not authenticate."
    [ -n "$resetOutput" ] && echo "Output: $resetOutput"
    exit 1
fi

echo "Password for user account '$username' has been reset successfully."
echo "Username: $username  Password: $password"

# Require a password change at next login
if pwpolicy -u "$username" -setpolicy "newPasswordRequired=1" > /dev/null 2>&1; then
    echo "Password must be changed at next login."
else
    echo "WARNING: Could not set 'change password at next login' for '$username'."
fi

# The old login keychain stays locked with the old password.
echo "Note: at next login macOS will ask to update or create a new login keychain."

echo "Script execution completed."
