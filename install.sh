#!/usr/bin/env bash

set -Eeuo pipefail

readonly MANIFEST_NAME=".orbyte-managed-files"
readonly AUTOSTART_META_NAME=".orbyte-autostart-managed"
readonly LOCK_NAME=".pocket-dots.install-lock"
readonly TRANSACTION_NAME=".pocket-dots.install-transaction"
readonly LOCK_MARKER="orbyte-install-lock-v1"
readonly TRANSACTION_MARKER="orbyte-install-transaction-v1"
readonly MANIFEST_V1_HEADER="orbyte-managed-files-v1"
readonly MANIFEST_HEADER="orbyte-managed-files-v2"
readonly AUTOSTART_HEADER="orbyte-autostart-managed-v1"

readonly -a MANAGED_FILES=(
    "shell.qml"
    "components/AlbumArt.qml"
    "components/AudioBars.qml"
    "components/CompactView.qml"
    "components/ExpandedView.qml"
    "components/Island.qml"
    "components/MarqueeText.qml"
    "components/PowerMenu.qml"
    "components/SettingsWindow.qml"
    "config/Settings.qml"
    "services/Cava.qml"
    "services/PanelWatcher.qml"
    "services/Spotify.qml"
    "services/SystemMonitor.qml"
    "services/WallpaperAccent.qml"
    "utils/TextUtils.js"
    "cava-pocketdots.conf"
    "LICENSE"
    "README.md"
)

readonly -a REQUIRED_COMMANDS=(
    "rpm"
    "qs"
    "loginctl"
    "systemctl"
    "busctl"
    "cp"
    "mkdir"
    "mv"
    "rm"
    "mktemp"
    "cmp"
    "grep"
    "rmdir"
    "sha256sum"
    "ln"
)

readonly -a REQUIRED_PACKAGES=(
    "quickshell"
    "qt6-qtdeclarative"
    "systemd"
    "coreutils"
    "plasma-workspace"
    "kwin"
)

LOCK_DIR=""
TRANSACTION_DIR=""
WORK_DIR=""
LOCK_HELD=false
SOURCE_DIR=""
CONFIG_HOME=""
QUICKSHELL_HOME=""
TARGET_DIR=""
AUTOSTART_DIR=""
AUTOSTART_ENTRY=""
MANIFEST_VERSION=""
OWNERSHIP_MIGRATION_REQUIRED=false
declare -A MANIFEST_HASHES=()
declare -A MANIFEST_PATHS=()

fail() {
    printf 'Orbyte installer: %s\n' "$*" >&2
    return 1
}

fedora_package_for_command() {
    case "$1" in
        qs) printf 'quickshell\n' ;;
        rpm) printf 'rpm\n' ;;
        loginctl|systemctl|busctl) printf 'systemd\n' ;;
        cmp) printf 'diffutils\n' ;;
        grep) printf 'grep\n' ;;
        *) printf 'coreutils\n' ;;
    esac
}

contains_managed_file() {
    local candidate=$1
    local file

    for file in "${MANAGED_FILES[@]}"; do
        if [[ $candidate == "$file" ]]; then
            return 0
        fi
    done
    return 1
}

contains_transaction_file() {
    local candidate=$1
    [[ $candidate == "$MANIFEST_NAME" || $candidate == "config/settings.json" ]] ||
        contains_managed_file "$candidate"
}

sha256_file() {
    local digest
    read -r digest _ < <(sha256sum -- "$1")
    if [[ ! $digest =~ ^[0-9a-f]{64}$ ]]; then
        fail "could not calculate a valid SHA-256 digest for: $1"
        return 1
    fi
    printf '%s\n' "$digest"
}

check_dependencies() {
    local tool
    local package
    local -a missing_commands=()
    local -a missing_packages=()

    for tool in "${REQUIRED_COMMANDS[@]}"; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            package=$(fedora_package_for_command "$tool")
            missing_commands+=("$tool (Fedora package: $package)")
        fi
    done

    if ((${#missing_commands[@]})); then
        printf 'Orbyte installer: required commands are missing:\n' >&2
        printf '  - %s\n' "${missing_commands[@]}" >&2
        printf 'Install the listed Fedora packages, then retry. No packages were installed.\n' >&2
        return 1
    fi

    for package in "${REQUIRED_PACKAGES[@]}"; do
        if ! rpm -q "$package" >/dev/null 2>&1; then
            missing_packages+=("$package")
        fi
    done

    if ((${#missing_packages[@]})); then
        printf 'Orbyte installer: required Fedora packages are missing:\n' >&2
        printf '  - %s\n' "${missing_packages[@]}" >&2
        printf 'Install them with: sudo dnf install' >&2
        printf ' %s' "${missing_packages[@]}" >&2
        printf '\nNo packages were installed.\n' >&2
        return 1
    fi

    if command -v cava >/dev/null 2>&1; then
        printf 'Optional integration available: CAVA.\n'
    else
        printf 'Optional integration unavailable: CAVA visualizer (install Fedora package cava if wanted).\n'
    fi

    if command -v upower >/dev/null 2>&1; then
        printf 'Optional integration available: UPower command/service.\n'
    else
        printf 'Optional integration unavailable: UPower battery status (install Fedora package upower if wanted).\n'
    fi

    printf 'Optional integration: an MPRIS-compatible media player; none is required by the installer.\n'
}

resolve_config_home() {
    local requested=${XDG_CONFIG_HOME:-}
    local home=${HOME:-}

    if [[ -n $requested && $requested == /* ]]; then
        while [[ $requested == */ && $requested != "/" ]]; do
            requested=${requested%/}
        done
        if [[ $requested != "/" ]]; then
            CONFIG_HOME=$requested
            return 0
        fi
    fi

    if [[ $home != /* || $home == "/" ]]; then
        fail "XDG_CONFIG_HOME is not a valid absolute user path and HOME is unset or invalid. Set an absolute XDG_CONFIG_HOME or HOME, then retry."
        return 1
    fi

    while [[ $home == */ && $home != "/" ]]; do
        home=${home%/}
    done
    CONFIG_HOME="$home/.config"
}

resolve_source_dir() {
    local source_path=${BASH_SOURCE[0]}

    if [[ $source_path != */* ]]; then
        source_path="./$source_path"
    fi

    SOURCE_DIR=$(cd -- "${source_path%/*}" && pwd -P)
}

validate_source() {
    local file

    for file in "${MANAGED_FILES[@]}" "config/settings.json"; do
        if [[ ! -f $SOURCE_DIR/$file || -L $SOURCE_DIR/$file ]]; then
            fail "required release file is missing or is a symlink: $file"
            return 1
        fi
    done

    for file in components config services utils; do
        if [[ ! -d $SOURCE_DIR/$file || -L $SOURCE_DIR/$file ]]; then
            fail "required release directory is missing or is a symlink: $file"
            return 1
        fi
    done
}

validate_manifest() {
    local manifest=$TARGET_DIR/$MANIFEST_NAME
    local line=""
    local header_seen=false
    local file=""
    local digest=""
    local entry=""
    local seen_count=0
    declare -A seen=()

    MANIFEST_VERSION=""
    MANIFEST_HASHES=()
    MANIFEST_PATHS=()

    if [[ ! -f $manifest || -L $manifest ]]; then
        fail "the existing Orbyte ownership manifest is not a regular file; refusing to replace it"
        return 1
    fi

    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $header_seen == false ]]; then
            case "$line" in
                "$MANIFEST_V1_HEADER") MANIFEST_VERSION=1 ;;
                "$MANIFEST_HEADER") MANIFEST_VERSION=2 ;;
                *)
                    fail "the existing ownership manifest has an unsupported header; refusing to guess which files are safe"
                    return 1
                    ;;
            esac
            header_seen=true
            continue
        fi

        if [[ $MANIFEST_VERSION == 1 ]]; then
            file=$line
        else
            if [[ ! $line =~ ^([0-9a-f]{64})\ \ ([A-Za-z0-9._/-]+)$ ]]; then
                fail "the v2 ownership manifest contains a malformed record; refusing to proceed"
                return 1
            fi
            digest=${BASH_REMATCH[1]}
            file=${BASH_REMATCH[2]}
        fi

        if ! contains_managed_file "$file"; then
            fail "the ownership manifest contains an unknown or unsafe path; refusing to proceed: $file"
            return 1
        fi
        if [[ ${seen[$file]+present} ]]; then
            fail "the ownership manifest contains a duplicate path; refusing to proceed: $file"
            return 1
        fi
        seen[$file]=1
        MANIFEST_PATHS[$file]=1
        if [[ $MANIFEST_VERSION == 2 ]]; then
            MANIFEST_HASHES[$file]=$digest
        fi
        ((seen_count += 1))
    done < "$manifest"

    if [[ $header_seen == false ]]; then
        fail "the existing ownership manifest is empty; refusing to update it"
        return 1
    fi

    if ((${seen_count} != ${#MANAGED_FILES[@]})); then
        fail "the ownership manifest is incomplete; refusing to proceed"
        return 1
    fi
    for file in "${MANAGED_FILES[@]}"; do
        if [[ ! ${seen[$file]+present} ]]; then
            fail "the ownership manifest is missing a managed path; refusing to proceed: $file"
            return 1
        fi
    done
}

manifest_owns_file() {
    local candidate=$1
    [[ ${MANIFEST_PATHS[$candidate]+present} ]]
}

is_legacy_installation() {
    [[ -f $TARGET_DIR/shell.qml && ! -L $TARGET_DIR/shell.qml ]] &&
        [[ -f $TARGET_DIR/components/Island.qml && ! -L $TARGET_DIR/components/Island.qml ]] &&
        [[ -f $TARGET_DIR/services/PanelWatcher.qml && ! -L $TARGET_DIR/services/PanelWatcher.qml ]] &&
        [[ -f $TARGET_DIR/config/Settings.qml && ! -L $TARGET_DIR/config/Settings.qml ]] &&
        grep -Fq "ShellRoot {" "$TARGET_DIR/shell.qml" &&
        grep -Fq "Quickshell.screens" "$TARGET_DIR/shell.qml"
}

validate_target() {
    local file
    local destination
    local installed_digest
    local recognized_legacy=false
    local valid_manifest=false
    OWNERSHIP_MIGRATION_REQUIRED=false

    if [[ -L $TARGET_DIR || (-e $TARGET_DIR && ! -d $TARGET_DIR) ]]; then
        fail "the installation target exists but is not a real directory: $TARGET_DIR"
        return 1
    fi

    for file in components config services utils; do
        destination=$TARGET_DIR/$file
        if [[ -L $destination || (-e $destination && ! -d $destination) ]]; then
            fail "refusing to write through a non-directory or symlink: $destination"
            return 1
        fi
    done

    if [[ -e $TARGET_DIR/$MANIFEST_NAME || -L $TARGET_DIR/$MANIFEST_NAME ]]; then
        validate_manifest
        valid_manifest=true
        if [[ $MANIFEST_VERSION == 1 ]]; then
            OWNERSHIP_MIGRATION_REQUIRED=true
        fi
    elif is_legacy_installation; then
        recognized_legacy=true
        OWNERSHIP_MIGRATION_REQUIRED=true
    fi

    for file in "${MANAGED_FILES[@]}"; do
        destination=$TARGET_DIR/$file
        if [[ -L $destination || (-e $destination && ! -f $destination) ]]; then
            fail "refusing to replace a non-regular file or symlink: $destination"
            return 1
        fi
        if [[ -e $destination && $valid_manifest == false && $recognized_legacy == false ]]; then
            fail "refusing to overwrite an unrelated file without an Orbyte ownership record: $destination"
            return 1
        fi
        if [[ -e $destination && $valid_manifest == true ]] &&
                ! manifest_owns_file "$file"; then
            fail "refusing to overwrite a file not listed as Orbyte-owned: $destination"
            return 1
        fi
        if [[ -e $destination && $valid_manifest == true &&
                $MANIFEST_VERSION == 2 ]]; then
            installed_digest=$(sha256_file "$destination")
            if [[ $installed_digest != "${MANIFEST_HASHES[$file]}" ]]; then
                fail "managed file has changed since installation; preserving it instead of overwriting: $destination"
                return 1
            fi
        fi
    done

    destination=$TARGET_DIR/config/settings.json
    if [[ -L $destination ]]; then
        printf 'Preserving legacy settings symlink without modifying its target: %s\n' "$destination"
    elif [[ -e $destination && ! -f $destination ]]; then
        fail "legacy settings path exists but is not a regular file; refusing to change it: $destination"
        return 1
    fi

    destination=$TARGET_DIR/$MANIFEST_NAME
    if [[ -e $destination && ! -f $destination ]]; then
        fail "ownership manifest path is not a regular file: $destination"
        return 1
    fi
}

confirm_ownership_migration() {
    local answer=""

    if [[ $OWNERSHIP_MIGRATION_REQUIRED != true ]]; then
        return 0
    fi

    printf 'Orbyte must replace the allowlisted runtime files with this release before it can record trustworthy SHA-256 ownership hashes.\n' >&2
    printf 'This will overwrite any edits to those runtime files. Unrelated files, settings, and config/settings.json will be preserved.\n' >&2
    printf 'Proceed with this explicit v1/legacy migration? [y/N] ' >&2
    if ! IFS= read -r answer; then
        answer=""
    fi
    case "$answer" in
        y|Y|yes|YES|Yes)
            printf 'Proceeding with explicit packaged-file ownership migration.\n'
            ;;
        *)
            fail "ownership migration was not confirmed; no installation files were changed"
            return 1
            ;;
    esac
}

write_manifest() {
    local manifest=$1
    local source_dir=$2
    local file
    local digest

    printf '%s\n' "$MANIFEST_HEADER" > "$manifest"
    for file in "${MANAGED_FILES[@]}"; do
        digest=$(sha256_file "$source_dir/$file")
        printf '%s  %s\n' "$digest" "$file" >> "$manifest"
    done
}

write_phase() {
    local directory=$1
    local phase=$2

    printf '%s\n' "$phase" > "$directory/phase.new"
    mv -T -- "$directory/phase.new" "$directory/phase"
}

remove_payload_directory() {
    local directory=$1
    local file
    local nested

    if [[ ! -d $directory || -L $directory ]]; then
        fail "staging payload is not a real directory; preserving it: $directory"
        return 1
    fi

    for nested in components config services utils; do
        if [[ -L $directory/$nested ]]; then
            fail "staging payload contains a symlink; preserving it: $directory/$nested"
            return 1
        fi
    done

    for file in "${MANAGED_FILES[@]}" "$MANIFEST_NAME" "config/settings.json"; do
        if [[ -e $directory/$file || -L $directory/$file ]]; then
            if ! rm -f -- "$directory/$file"; then
                fail "could not clean installer-owned staged file: $directory/$file"
                return 1
            fi
        fi
    done

    for nested in components config services utils; do
        if [[ -d $directory/$nested ]] && ! rmdir -- "$directory/$nested"; then
            fail "staging contains unexpected files; preserving it for inspection: $directory/$nested"
            return 1
        fi
    done
}

cleanup_transaction_directory() {
    local directory=$1
    local nested

    if [[ ! -d $directory || -L $directory ]]; then
        fail "transaction path is not a real directory: $directory"
        return 1
    fi
    if [[ ! -f $directory/marker || -L $directory/marker ]] ||
            [[ $(< "$directory/marker") != "$TRANSACTION_MARKER" ]]; then
        fail "transaction marker is invalid; preserving transaction data: $directory"
        return 1
    fi

    for nested in stage backup delivery; do
        if [[ -L $directory/$nested ]]; then
            fail "transaction contains a symlink; preserving it: $directory/$nested"
            return 1
        fi
        if [[ -d $directory/$nested ]]; then
            remove_payload_directory "$directory/$nested" || return 1
            if ! rmdir -- "$directory/$nested"; then
                fail "could not remove empty transaction directory: $directory/$nested"
                return 1
            fi
        fi
    done

    for nested in marker phase phase.new journal; do
        if [[ -e $directory/$nested || -L $directory/$nested ]]; then
            if ! rm -f -- "$directory/$nested"; then
                fail "could not remove transaction metadata: $directory/$nested"
                return 1
            fi
        fi
    done

    if ! rmdir -- "$directory"; then
        fail "transaction contains unexpected data; preserving it for inspection: $directory"
        return 1
    fi
}

restore_transaction() {
    local operation
    local file
    local line
    local backup
    local staged
    local destination
    local parent
    local temporary
    local nested
    local phase="preparing"

    if [[ -f $TRANSACTION_DIR/phase && ! -L $TRANSACTION_DIR/phase ]]; then
        IFS= read -r phase < "$TRANSACTION_DIR/phase" || true
    fi

    case "$phase" in
        preparing)
            ;;
        applying)
            if [[ ! -f $TRANSACTION_DIR/journal || -L $TRANSACTION_DIR/journal ]]; then
                fail "an interrupted update has no valid journal; preserving it for recovery: $TRANSACTION_DIR"
                return 1
            fi
            if [[ -L $TARGET_DIR || (-e $TARGET_DIR && ! -d $TARGET_DIR) ]]; then
                fail "refusing recovery through a changed installation path: $TARGET_DIR"
                return 1
            fi
            for nested in components config services utils; do
                if [[ -L $TARGET_DIR/$nested ||
                        (-e $TARGET_DIR/$nested && ! -d $TARGET_DIR/$nested) ]]; then
                    fail "refusing recovery through a changed installation directory: $TARGET_DIR/$nested"
                    return 1
                fi
            done
            for nested in stage backup delivery; do
                if [[ ! -d $TRANSACTION_DIR/$nested ||
                        -L $TRANSACTION_DIR/$nested ]]; then
                    fail "interrupted update transaction directory is missing or unsafe: $TRANSACTION_DIR/$nested"
                    return 1
                fi
            done

            while IFS='|' read -r operation file; do
                if ! contains_transaction_file "$file"; then
                    fail "interrupted update journal contains an unknown path; preserving it: $file"
                    return 1
                fi

                destination=$TARGET_DIR/$file
                backup=$TRANSACTION_DIR/backup/$file
                staged=$TRANSACTION_DIR/stage/$file

                case "$operation" in
                    B)
                        if [[ ! -f $backup || -L $backup ]]; then
                            fail "cannot restore the previous file; backup is missing or invalid: $backup"
                            return 1
                        fi
                        if [[ -e $destination || -L $destination ]]; then
                            if [[ -L $destination || ! -f $destination ]]; then
                                fail "refusing to overwrite a changed non-regular file during recovery: $destination"
                                return 1
                            fi
                            if ! cmp -s -- "$backup" "$destination" &&
                                    ! cmp -s -- "$staged" "$destination"; then
                                fail "file changed during interrupted installation; preserving it and the recovery data: $destination"
                                return 1
                            fi
                        fi

                        parent=${file%/*}
                        if [[ $parent == "$file" ]]; then
                            parent=""
                        fi
                        if [[ -n $parent ]]; then
                            mkdir -p -- "$TARGET_DIR/$parent"
                        else
                            mkdir -p -- "$TARGET_DIR"
                        fi

                        mkdir -p -- "$TRANSACTION_DIR/delivery/${parent:-.}"
                        temporary=$TRANSACTION_DIR/delivery/$file
                        cp -p -- "$backup" "$temporary"
                        mv -T -- "$temporary" "$destination"
                        ;;
                    N)
                        if [[ -e $destination || -L $destination ]]; then
                            if [[ -L $destination || ! -f $destination ]] ||
                                    ! cmp -s -- "$staged" "$destination"; then
                                fail "refusing to remove a file changed during interrupted installation: $destination"
                                return 1
                            fi
                            rm -f -- "$destination"
                        fi
                        ;;
                    *)
                        fail "interrupted update journal has an invalid operation; preserving it: $operation"
                        return 1
                        ;;
                esac
            done < "$TRANSACTION_DIR/journal"
            ;;
        committed)
            ;;
        *)
            fail "interrupted update has an unknown state; preserving it for inspection: $phase"
            return 1
            ;;
    esac

    cleanup_transaction_directory "$TRANSACTION_DIR"
}

recover_interrupted_install() {
    local phase="preparing"

    if [[ ! -e $TRANSACTION_DIR && ! -L $TRANSACTION_DIR ]]; then
        return 0
    fi

    if [[ ! -d $TRANSACTION_DIR || -L $TRANSACTION_DIR ]] ||
            [[ ! -f $TRANSACTION_DIR/marker || -L $TRANSACTION_DIR/marker ]] ||
            [[ $(< "$TRANSACTION_DIR/marker") != "$TRANSACTION_MARKER" ]]; then
        fail "an unrelated or invalid path blocks installer recovery; preserving it: $TRANSACTION_DIR"
        return 1
    fi

    if [[ -f $TRANSACTION_DIR/phase && ! -L $TRANSACTION_DIR/phase ]]; then
        IFS= read -r phase < "$TRANSACTION_DIR/phase" || true
    fi

    printf 'Recovering interrupted Orbyte installation (%s).\n' "$phase"
    restore_transaction
}

acquire_lock() {
    local candidate
    local lock_pid=""
    local existing_marker

    if [[ -e $LOCK_DIR || -L $LOCK_DIR ]]; then
        if [[ ! -d $LOCK_DIR || -L $LOCK_DIR ]] ||
                [[ ! -f $LOCK_DIR/marker || -L $LOCK_DIR/marker ]]; then
            fail "an unrelated path blocks the installer lock; preserving it: $LOCK_DIR"
            return 1
        fi

        existing_marker=$(< "$LOCK_DIR/marker")
        if [[ $existing_marker != "$LOCK_MARKER" ]]; then
            fail "installer lock marker is invalid; preserving it: $LOCK_DIR"
            return 1
        fi

        if [[ -f $LOCK_DIR/pid && ! -L $LOCK_DIR/pid ]]; then
            lock_pid=$(< "$LOCK_DIR/pid")
        fi
        if [[ $lock_pid =~ ^[0-9]+$ ]] && kill -0 "$lock_pid" 2>/dev/null; then
            fail "another Orbyte installer is running (PID $lock_pid)"
            return 1
        fi

        rm -f -- "$LOCK_DIR/marker" "$LOCK_DIR/pid"
        if ! rmdir -- "$LOCK_DIR"; then
            fail "could not remove stale installer lock; preserving it: $LOCK_DIR"
            return 1
        fi
    fi

    candidate=$(mktemp -d "$QUICKSHELL_HOME/.pocket-dots.install-lock.XXXXXX")
    printf '%s\n' "$LOCK_MARKER" > "$candidate/marker"
    printf '%s\n' "$$" > "$candidate/pid"
    if ! mv -T -- "$candidate" "$LOCK_DIR"; then
        rm -f -- "$candidate/marker" "$candidate/pid"
        rmdir -- "$candidate"
        fail "another installer acquired the lock; retry after it finishes"
        return 1
    fi
    LOCK_HELD=true
}

release_lock() {
    if [[ $LOCK_HELD != true ]]; then
        return 0
    fi

    if [[ -d $LOCK_DIR && ! -L $LOCK_DIR &&
            -f $LOCK_DIR/marker && ! -L $LOCK_DIR/marker &&
            $(< "$LOCK_DIR/marker") == "$LOCK_MARKER" ]]; then
        rm -f -- "$LOCK_DIR/marker" "$LOCK_DIR/pid"
        if ! rmdir -- "$LOCK_DIR"; then
            fail "could not remove installer lock; remove it only after confirming no installer is running: $LOCK_DIR"
            return 1
        fi
    else
        fail "installer lock changed unexpectedly; preserving it: $LOCK_DIR"
        return 1
    fi
    LOCK_HELD=false
}

cleanup_work_directory() {
    local directory=$1

    if [[ ! -e $directory && ! -L $directory ]]; then
        return 0
    fi
    cleanup_transaction_directory "$directory"
}

cleanup_orphaned_work_directories() {
    local directory
    local marker
    local -a candidates=()

    shopt -s nullglob
    candidates=("$QUICKSHELL_HOME"/.pocket-dots.install-work.*)
    shopt -u nullglob

    for directory in "${candidates[@]}"; do
        if [[ ! -d $directory || -L $directory ||
                ! -f $directory/marker || -L $directory/marker ]]; then
            continue
        fi
        marker=$(< "$directory/marker")
        if [[ $marker != "$TRANSACTION_MARKER" ]]; then
            continue
        fi
        printf 'Cleaning abandoned Orbyte staging directory: %s\n' "$directory"
        cleanup_transaction_directory "$directory"
    done
}

cleanup_orphaned_lock_candidates() {
    local directory
    local marker
    local candidate_pid=""
    local -a candidates=()

    shopt -s nullglob
    candidates=("$QUICKSHELL_HOME"/"$LOCK_NAME".*)
    shopt -u nullglob

    for directory in "${candidates[@]}"; do
        if [[ ! -d $directory || -L $directory ||
                ! -f $directory/marker || -L $directory/marker ]]; then
            continue
        fi
        marker=$(< "$directory/marker")
        if [[ $marker != "$LOCK_MARKER" ]]; then
            continue
        fi

        candidate_pid=""
        if [[ -f $directory/pid && ! -L $directory/pid ]]; then
            candidate_pid=$(< "$directory/pid")
        fi
        if [[ $candidate_pid =~ ^[0-9]+$ ]] &&
                kill -0 "$candidate_pid" 2>/dev/null; then
            continue
        fi

        rm -f -- "$directory/marker" "$directory/pid"
        if ! rmdir -- "$directory"; then
            fail "could not clean an abandoned installer lock candidate; preserving it: $directory"
            return 1
        fi
    done
}

handle_exit() {
    local status=$?
    local phase="preparing"

    trap - EXIT INT TERM

    if [[ -n $WORK_DIR && -d $WORK_DIR ]]; then
        if ! cleanup_work_directory "$WORK_DIR"; then
            status=1
        fi
        WORK_DIR=""
    fi

    if [[ $LOCK_HELD == true && (-e $TRANSACTION_DIR || -L $TRANSACTION_DIR) ]]; then
        if [[ -f $TRANSACTION_DIR/phase && ! -L $TRANSACTION_DIR/phase ]]; then
            IFS= read -r phase < "$TRANSACTION_DIR/phase" || true
        fi
        if [[ $phase == applying ]]; then
            if ! restore_transaction; then
                status=1
            fi
        elif [[ $phase == committed || $phase == preparing ]]; then
            if ! cleanup_transaction_directory "$TRANSACTION_DIR"; then
                status=1
            else
                TRANSACTION_DIR=""
            fi
        fi
    fi

    if ! release_lock; then
        status=1
    fi
    exit "$status"
}

prepare_transaction() {
    local file
    local destination
    local parent
    local -a action_files=()

    WORK_DIR=$(mktemp -d "$QUICKSHELL_HOME/.pocket-dots.install-work.XXXXXX")
    printf '%s\n' "$TRANSACTION_MARKER" > "$WORK_DIR/marker"
    printf '%s\n' "preparing" > "$WORK_DIR/phase"
    mkdir -p -- "$WORK_DIR/stage" "$WORK_DIR/backup" "$WORK_DIR/delivery"

    for file in "${MANAGED_FILES[@]}"; do
        if [[ $file == */* ]]; then
            mkdir -p -- "$WORK_DIR/stage/${file%/*}"
        fi
        cp -p -- "$SOURCE_DIR/$file" "$WORK_DIR/stage/$file"
        if [[ $file == "README.md" ]]; then
            prepare_installed_readme "$SOURCE_DIR/$file" "$WORK_DIR/stage/$file"
        fi
    done
    write_manifest "$WORK_DIR/stage/$MANIFEST_NAME" "$WORK_DIR/stage"

    if [[ ! -e $TARGET_DIR/config/settings.json && ! -L $TARGET_DIR/config/settings.json ]]; then
        mkdir -p -- "$WORK_DIR/stage/config"
        cp -p -- "$SOURCE_DIR/config/settings.json" "$WORK_DIR/stage/config/settings.json"
        action_files+=("config/settings.json")
    fi

    action_files+=("${MANAGED_FILES[@]}" "$MANIFEST_NAME")
    mkdir -p -- "$TARGET_DIR" "$TARGET_DIR/components" "$TARGET_DIR/config" \
        "$TARGET_DIR/services" "$TARGET_DIR/utils"

    : > "$WORK_DIR/journal"
    for file in "${action_files[@]}"; do
        destination=$TARGET_DIR/$file
        parent=${file%/*}
        if [[ $parent == "$file" ]]; then
            parent=""
        fi

        if [[ -e $destination || -L $destination ]]; then
            if [[ -L $destination || ! -f $destination ]]; then
                fail "destination changed while preparing the update; refusing to replace it: $destination"
                return 1
            fi
            mkdir -p -- "$WORK_DIR/backup/${parent:-.}"
            cp -p -- "$destination" "$WORK_DIR/backup/$file"
            printf 'B|%s\n' "$file" >> "$WORK_DIR/journal"
        else
            printf 'N|%s\n' "$file" >> "$WORK_DIR/journal"
        fi
    done

    write_phase "$WORK_DIR" "applying"
    if ! mv -T -- "$WORK_DIR" "$TRANSACTION_DIR"; then
        fail "could not publish the installation transaction; no target files were changed"
        return 1
    fi
    WORK_DIR=""
}

prepare_installed_readme() {
    local source=$1
    local destination=$2
    local temporary="${destination}.tmp"
    local line
    local in_screenshots=false

    cp -p -- "$source" "$temporary"
    {
        while IFS= read -r line || [[ -n $line ]]; do
            if [[ $line == "## Screenshots" ]]; then
                printf '%s\n\n' "$line" \
                    "The screenshot gallery is in the repository README; its image files are not included in the runtime installation."
                in_screenshots=true
                continue
            fi
            if [[ $in_screenshots == true ]]; then
                if [[ $line == '## '* ]]; then
                    in_screenshots=false
                else
                    continue
                fi
            fi
            line=${line/'[`install.sh`](./install.sh)'/'`install.sh`'}
            line=${line/'[`tests/run_tests.py`](./tests/run_tests.py)'/'`tests/run_tests.py`'}
            printf '%s\n' "$line"
        done < "$source"
    } > "$temporary"
    mv -T -- "$temporary" "$destination"
}

apply_transaction() {
    local file
    local destination
    local expected

    while IFS='|' read -r _ file; do
        [[ -n $file ]] || continue
        destination=$TARGET_DIR/$file
        mkdir -p -- "${destination%/*}"
        if [[ $file == */* ]]; then
            mkdir -p -- "$TRANSACTION_DIR/delivery/${file%/*}"
        fi
        cp -p -- "$TRANSACTION_DIR/stage/$file" "$TRANSACTION_DIR/delivery/$file"
        mv -T -- "$TRANSACTION_DIR/delivery/$file" "$destination"
    done < "$TRANSACTION_DIR/journal"

    for file in "${MANAGED_FILES[@]}"; do
        expected=$SOURCE_DIR/$file
        if [[ $file == "README.md" ]]; then
            expected=$TRANSACTION_DIR/stage/$file
        fi
        if ! cmp -s -- "$expected" "$TARGET_DIR/$file"; then
            fail "installed file verification failed; rolling back: $file"
            return 1
        fi
    done
    if ! cmp -s -- "$TRANSACTION_DIR/stage/$MANIFEST_NAME" "$TARGET_DIR/$MANIFEST_NAME"; then
        fail "ownership manifest verification failed; rolling back"
        return 1
    fi

    if [[ -f $TRANSACTION_DIR/stage/config/settings.json ]]; then
        if [[ ! -f $TARGET_DIR/config/settings.json ]] ||
                ! cmp -s -- "$TRANSACTION_DIR/stage/config/settings.json" "$TARGET_DIR/config/settings.json"; then
            fail "legacy settings seed verification failed; rolling back"
            return 1
        fi
    fi

    write_phase "$TRANSACTION_DIR" "committed"
}

check_safe_mode_commands() {
    local tool
    local package
    local -a required=("cp" "mkdir" "mv" "rm" "mktemp" "cmp" "grep" "rmdir" "sha256sum" "ln")
    local -a missing=()

    for tool in "${required[@]}"; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            package=$(fedora_package_for_command "$tool")
            missing+=("$tool (Fedora package: $package)")
        fi
    done
    if ((${#missing[@]})); then
        printf 'Orbyte: required local file-management commands are missing:\n' >&2
        printf '  - %s\n' "${missing[@]}" >&2
        printf 'Install the listed Fedora packages, then retry. No packages were installed.\n' >&2
        return 1
    fi
}

begin_locked_operation() {
    if [[ -L $QUICKSHELL_HOME || (-e $QUICKSHELL_HOME && ! -d $QUICKSHELL_HOME) ]]; then
        fail "Quickshell configuration path is not a real directory: $QUICKSHELL_HOME"
        return 1
    fi
    mkdir -p -- "$QUICKSHELL_HOME"
    acquire_lock
    trap handle_exit EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    cleanup_orphaned_lock_candidates
    cleanup_orphaned_work_directories
    recover_interrupted_install
}

validate_installed_v2_files() {
    local file
    local path
    local parent
    local digest

    if [[ -L $TARGET_DIR || ! -d $TARGET_DIR ]]; then
        fail "the Orbyte installation directory is missing or unsafe: $TARGET_DIR"
        return 1
    fi
    if ! validate_manifest; then
        return 1
    fi
    if [[ $MANIFEST_VERSION != 2 ]]; then
        fail "autostart requires a v2 ownership manifest; run the installer and explicitly confirm the v1 migration first"
        return 1
    fi

    for file in "${MANAGED_FILES[@]}"; do
        path=$TARGET_DIR/$file
        if [[ $file == */* ]]; then
            parent=$TARGET_DIR/${file%/*}
            if [[ -L $parent || (-e $parent && ! -d $parent) ]]; then
                fail "installed file parent is unsafe: $parent"
                return 1
            fi
        fi
        if [[ ! -f $path || -L $path ]]; then
            fail "installed file is missing or unsafe; refusing to enable autostart: $path"
            return 1
        fi
        digest=$(sha256_file "$path")
        if [[ $digest != "${MANIFEST_HASHES[$file]}" ]]; then
            fail "installed file has changed since installation; refusing to enable autostart: $path"
            return 1
        fi
    done
}

validate_autostart_directory() {
    if [[ -L $AUTOSTART_DIR || (-e $AUTOSTART_DIR && ! -d $AUTOSTART_DIR) ]]; then
        fail "XDG autostart path is not a real directory; preserving it: $AUTOSTART_DIR"
        return 1
    fi
}

validate_autostart_metadata() {
    local metadata=$TARGET_DIR/$AUTOSTART_META_NAME
    local -a lines=()

    if [[ ! -f $metadata || -L $metadata ]]; then
        fail "Orbyte autostart ownership metadata is missing or unsafe; preserving the desktop entry"
        return 1
    fi
    mapfile -t lines < "$metadata"
    if ((${#lines[@]} != 2)) ||
            [[ ${lines[0]} != "$AUTOSTART_HEADER" ]] ||
            [[ ! ${lines[1]} =~ ^[0-9a-f]{64}$ ]]; then
        fail "Orbyte autostart ownership metadata is malformed; preserving the desktop entry"
        return 1
    fi
    AUTOSTART_HASH=${lines[1]}
}

enable_autostart() {
    local metadata=$TARGET_DIR/$AUTOSTART_META_NAME
    local entry_stage=""
    local metadata_stage=""
    local digest=""
    local current_digest=""

    validate_installed_v2_files
    validate_autostart_directory

    if [[ -e $metadata || -L $metadata ]]; then
        validate_autostart_metadata
        if [[ -f $AUTOSTART_ENTRY && ! -L $AUTOSTART_ENTRY ]]; then
            current_digest=$(sha256_file "$AUTOSTART_ENTRY")
            if [[ $current_digest == "$AUTOSTART_HASH" ]]; then
                printf 'Orbyte autostart is already enabled.\n'
                return 0
            fi
            fail "the owned autostart entry was modified; preserving it: $AUTOSTART_ENTRY"
            return 1
        fi
        if [[ -e $AUTOSTART_ENTRY || -L $AUTOSTART_ENTRY ]]; then
            fail "the autostart destination is not a regular file; preserving it: $AUTOSTART_ENTRY"
            return 1
        fi
        rm -f -- "$metadata"
    fi

    if [[ -e $AUTOSTART_ENTRY || -L $AUTOSTART_ENTRY ]]; then
        fail "autostart destination already exists and is not Orbyte-owned; refusing to overwrite or claim it: $AUTOSTART_ENTRY"
        return 1
    fi
    mkdir -p -- "$AUTOSTART_DIR"
    validate_autostart_directory

    entry_stage=$(mktemp "$AUTOSTART_DIR/.orbyte-pocket-dots-entry.XXXXXX")
    metadata_stage=$(mktemp "$TARGET_DIR/.orbyte-autostart-meta.XXXXXX")
    cat > "$entry_stage" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Orbyte
Comment=Start Orbyte desktop companion
Exec=/usr/bin/qs --no-duplicate --config pocket-dots --daemonize
Terminal=false
DESKTOP
    digest=$(sha256_file "$entry_stage")
    printf '%s\n%s\n' "$AUTOSTART_HEADER" "$digest" > "$metadata_stage"

    if ! ln -T -- "$metadata_stage" "$metadata"; then
        rm -f -- "$entry_stage" "$metadata_stage"
        fail "could not create Orbyte autostart ownership metadata without replacing an existing file"
        return 1
    fi
    if ! ln -T -- "$entry_stage" "$AUTOSTART_ENTRY"; then
        if [[ -f $metadata && ! -L $metadata ]] &&
                cmp -s -- "$metadata_stage" "$metadata"; then
            rm -f -- "$metadata"
        fi
        rm -f -- "$entry_stage" "$metadata_stage"
        fail "autostart destination appeared during creation; preserving the existing entry: $AUTOSTART_ENTRY"
        return 1
    fi
    rm -f -- "$entry_stage" "$metadata_stage"
    printf 'Optional Orbyte autostart enabled at %s\n' "$AUTOSTART_ENTRY"
}

remove_owned_autostart() {
    local metadata=$TARGET_DIR/$AUTOSTART_META_NAME
    local metadata_digest=""
    local current_digest=""

    AUTOSTART_OUTCOME=""
    if [[ ! -e $metadata && ! -L $metadata ]]; then
        if [[ -e $AUTOSTART_ENTRY || -L $AUTOSTART_ENTRY ]]; then
            printf 'Preserving unowned autostart entry: %s\n' "$AUTOSTART_ENTRY"
            AUTOSTART_OUTCOME="unowned"
        else
            AUTOSTART_OUTCOME="absent"
        fi
        return 0
    fi

    if ! validate_autostart_metadata; then
        AUTOSTART_OUTCOME="invalid"
        return 1
    fi
    metadata_digest=$(sha256_file "$metadata")

    if [[ ! -e $AUTOSTART_ENTRY && ! -L $AUTOSTART_ENTRY ]]; then
        if [[ -f $metadata && ! -L $metadata ]] &&
                [[ $(sha256_file "$metadata") == "$metadata_digest" ]]; then
            rm -f -- "$metadata"
            AUTOSTART_OUTCOME="absent"
            return 0
        fi
        fail "autostart ownership metadata changed during disable; preserving it"
        AUTOSTART_OUTCOME="invalid"
        return 1
    fi
    if [[ ! -f $AUTOSTART_ENTRY || -L $AUTOSTART_ENTRY ]]; then
        fail "owned autostart path is not a regular file; preserving it: $AUTOSTART_ENTRY"
        AUTOSTART_OUTCOME="questionable"
        return 1
    fi

    current_digest=$(sha256_file "$AUTOSTART_ENTRY")
    if [[ $current_digest != "$AUTOSTART_HASH" ]]; then
        fail "owned autostart entry was modified; preserving it: $AUTOSTART_ENTRY"
        AUTOSTART_OUTCOME="modified"
        return 1
    fi

    if ! rm -f -- "$AUTOSTART_ENTRY"; then
        fail "could not remove verified Orbyte autostart entry: $AUTOSTART_ENTRY"
        AUTOSTART_OUTCOME="error"
        return 1
    fi
    if [[ -f $metadata && ! -L $metadata ]] &&
            [[ $(sha256_file "$metadata") == "$metadata_digest" ]]; then
        rm -f -- "$metadata"
    else
        fail "autostart entry was removed, but ownership metadata changed and was preserved"
        AUTOSTART_OUTCOME="error"
        return 1
    fi
    AUTOSTART_OUTCOME="removed"
    return 0
}

disable_autostart() {
    if [[ -L $TARGET_DIR || (-e $TARGET_DIR && ! -d $TARGET_DIR) ]]; then
        fail "Orbyte installation path is unsafe; preserving autostart data: $TARGET_DIR"
        return 1
    fi
    validate_autostart_directory
    remove_owned_autostart
    case "$AUTOSTART_OUTCOME" in
        removed) printf 'Optional Orbyte autostart disabled.\n' ;;
        absent) printf 'Optional Orbyte autostart is already disabled.\n' ;;
        unowned) printf 'No Orbyte autostart changes were made.\n' ;;
        *) return 1 ;;
    esac
}

uninstall_orbyte() {
    local manifest=$TARGET_DIR/$MANIFEST_NAME
    local manifest_digest=""
    local file
    local path
    local parent
    local digest
    local partial=false
    local any_managed_path=false

    if [[ ! -e $TARGET_DIR && ! -L $TARGET_DIR ]]; then
        printf 'Orbyte is already uninstalled; no files were changed.\n'
        return 0
    fi
    if [[ -L $TARGET_DIR || ! -d $TARGET_DIR ]]; then
        fail "installation target is not a real directory; preserving it: $TARGET_DIR"
        return 1
    fi

    if [[ ! -e $manifest && ! -L $manifest ]]; then
        for file in "${MANAGED_FILES[@]}"; do
            if [[ -e $TARGET_DIR/$file || -L $TARGET_DIR/$file ]]; then
                any_managed_path=true
                break
            fi
        done
        if [[ $any_managed_path == true ]]; then
            fail "ownership manifest is missing; refusing to delete any installation files"
            return 1
        fi
        printf 'No verifiable Orbyte-owned files remain; preserving the directory and all unrelated data.\n'
        return 0
    fi
    if ! validate_manifest; then
        fail "ownership manifest is invalid; refusing to delete any installation files"
        return 1
    fi
    if [[ $MANIFEST_VERSION != 2 ]]; then
        fail "v1 ownership records contain no content hashes; run the installer and explicitly confirm packaged-file migration before uninstalling"
        return 1
    fi
    manifest_digest=$(sha256_file "$manifest")

    validate_autostart_directory || partial=true
    if [[ $partial == false ]]; then
        if ! remove_owned_autostart; then
            partial=true
        elif [[ $AUTOSTART_OUTCOME == modified ||
                $AUTOSTART_OUTCOME == questionable ||
                $AUTOSTART_OUTCOME == invalid ||
                $AUTOSTART_OUTCOME == error ]]; then
            partial=true
        fi
    fi

    for file in "${MANAGED_FILES[@]}"; do
        path=$TARGET_DIR/$file
        if [[ $file == */* ]]; then
            parent=$TARGET_DIR/${file%/*}
            if [[ -L $parent || (-e $parent && ! -d $parent) ]]; then
                printf 'Skipping file with unsafe parent path: %s\n' "$path" >&2
                partial=true
                continue
            fi
        fi
        if [[ ! -e $path && ! -L $path ]]; then
            printf 'Already absent: %s\n' "$path"
            continue
        fi
        if [[ -L $path || ! -f $path ]]; then
            printf 'Skipping non-regular or symlinked managed path: %s\n' "$path" >&2
            partial=true
            continue
        fi
        digest=$(sha256_file "$path")
        if [[ $digest != "${MANIFEST_HASHES[$file]}" ]]; then
            printf 'Skipping modified managed file: %s\n' "$path" >&2
            partial=true
            continue
        fi
        if ! rm -f -- "$path"; then
            printf 'Could not remove verified managed file: %s\n' "$path" >&2
            partial=true
        fi
    done

    if [[ $partial == false ]]; then
        if [[ -f $manifest && ! -L $manifest ]] &&
                [[ $(sha256_file "$manifest") == "$manifest_digest" ]]; then
            rm -f -- "$manifest"
        else
            printf 'Ownership manifest changed during uninstall; preserving it.\n' >&2
            partial=true
        fi
    fi

    if [[ $partial == true ]]; then
        printf 'Orbyte uninstall was partial. Questionable or modified files and directories were preserved.\n' >&2
        return 1
    fi
    printf 'Orbyte managed files were removed. The installation directory and any unrelated or user data were preserved.\n'
}

main() {
    local mode="install"

    if (($# > 1)); then
        fail "usage: bash install.sh [--uninstall|--enable-autostart|--disable-autostart]"
        return 2
    fi
    if (($# == 1)); then
        case "$1" in
            --uninstall) mode="uninstall" ;;
            --enable-autostart) mode="enable-autostart" ;;
            --disable-autostart) mode="disable-autostart" ;;
            *)
                fail "unknown option: $1"
                printf 'Usage: bash install.sh [--uninstall|--enable-autostart|--disable-autostart]\n' >&2
                return 2
                ;;
        esac
    fi

    if ((EUID == 0)); then
        fail "do not run Orbyte installation or maintenance modes as root or with sudo"
        return 1
    fi

    resolve_config_home
    if [[ -e $CONFIG_HOME && ! -d $CONFIG_HOME ]]; then
        fail "XDG configuration path exists but is not a directory: $CONFIG_HOME"
        return 1
    fi

    QUICKSHELL_HOME="$CONFIG_HOME/quickshell"
    TARGET_DIR="$QUICKSHELL_HOME/pocket-dots"
    LOCK_DIR="$QUICKSHELL_HOME/$LOCK_NAME"
    TRANSACTION_DIR="$QUICKSHELL_HOME/$TRANSACTION_NAME"
    AUTOSTART_DIR="$CONFIG_HOME/autostart"
    AUTOSTART_ENTRY="$AUTOSTART_DIR/pocket-dots.desktop"

    case "$mode" in
        install)
            check_dependencies
            resolve_source_dir
            begin_locked_operation
            validate_source
            validate_target
            confirm_ownership_migration
            prepare_transaction
            apply_transaction
            cleanup_transaction_directory "$TRANSACTION_DIR"
            TRANSACTION_DIR=""
            printf 'Orbyte installed at %s\n' "$TARGET_DIR"
            printf 'Launch with: qs --no-duplicate --config pocket-dots\n'
            printf 'Settings and autostart files were not modified.\n'
            ;;
        uninstall)
            check_safe_mode_commands
            if [[ ! -e $TARGET_DIR && ! -L $TARGET_DIR ]]; then
                printf 'Orbyte is already uninstalled; no files were changed.\n'
                return 0
            fi
            begin_locked_operation
            uninstall_orbyte
            ;;
        enable-autostart|disable-autostart)
            check_safe_mode_commands
            if [[ ! -e $TARGET_DIR && ! -L $TARGET_DIR ]]; then
                if [[ $mode == disable-autostart ]]; then
                    validate_autostart_directory
                    if [[ -e $AUTOSTART_ENTRY || -L $AUTOSTART_ENTRY ]]; then
                        printf 'Preserving autostart entry without Orbyte ownership metadata: %s\n' "$AUTOSTART_ENTRY"
                    else
                        printf 'Optional Orbyte autostart is already disabled.\n'
                    fi
                    return 0
                fi
                fail "install Orbyte before enabling autostart"
                return 1
            fi
            begin_locked_operation
            if [[ $mode == enable-autostart ]]; then
                enable_autostart
            else
                disable_autostart
            fi
            ;;
    esac
}

main "$@"
