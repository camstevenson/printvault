#!/usr/bin/env bash
#
# PrintVault Release, Test, Code Sign, Package & Notarize Script
#
# Runs the Swift test suite, bumps the marketing version & build number across
# project files, builds a Release macOS .app bundle signed with Developer ID
# Application + Hardened Runtime, notarizes and staples the app and distributable
# artifacts (.dmg / .zip), and outputs SHA-256 checksums.
#
# macOS /bin/bash 3.2 compatible.

set -euo pipefail

# ---------------------------------------------------------------------------
# Constants & Paths
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

APP_NAME="PrintVault"
PROJECT_FILE="${REPO_ROOT}/PrintVault.xcodeproj"
PBXPROJ_FILE="${PROJECT_FILE}/project.pbxproj"
PROJECT_YML="${REPO_ROOT}/project.yml"
INFO_PLIST="${REPO_ROOT}/Sources/PrintVault/App/Info.plist"
ABOUT_VIEW="${REPO_ROOT}/Sources/PrintVault/Views/AboutView.swift"
ENV_FILE="${REPO_ROOT}/.env.release"

# Defaults
BUMP_MODE="patch"
EXPLICIT_BUILD_NUMBER=""
PACKAGE_FORMAT="both" # dmg | zip | both
ARCH_MODE="universal" # universal | arm64 | x86_64 | native
OUTPUT_DIR="${REPO_ROOT}/dist"
SKIP_TESTS=0
SKIP_NOTARIZE=0
ALLOW_DIRTY=0
DO_COMMIT=0
DO_TAG=0
DRY_RUN=0

# Runtime state (for cleanup / rollback)
WORK_DIR=""
BACKUP_DIR=""
VERSION_FILES_MODIFIED=0
RELEASE_COMPLETED=0

# ---------------------------------------------------------------------------
# Output Helpers
# ---------------------------------------------------------------------------
if [[ -t 1 ]]; then
  C_RESET=$'\033[0m'
  C_BOLD=$'\033[1m'
  C_DIM=$'\033[2m'
  C_RED=$'\033[31m'
  C_GREEN=$'\033[32m'
  C_YELLOW=$'\033[33m'
  C_BLUE=$'\033[34m'
  C_CYAN=$'\033[36m'
else
  C_RESET="" C_BOLD="" C_DIM="" C_RED="" C_GREEN="" C_YELLOW="" C_BLUE="" C_CYAN=""
fi

step()  { printf "\n%s==>%s %s%s%s\n" "${C_BLUE}${C_BOLD}" "${C_RESET}" "${C_BOLD}" "$*" "${C_RESET}"; }
info()  { printf "  %s•%s %s\n" "${C_CYAN}" "${C_RESET}" "$*"; }
ok()    { printf "  %s✓%s %s\n" "${C_GREEN}" "${C_RESET}" "$*"; }
warn()  { printf "  %s!%s %s%s%s\n" "${C_YELLOW}${C_BOLD}" "${C_RESET}" "${C_YELLOW}" "$*" "${C_RESET}" >&2; }
die()   { printf "\n%sError:%s %s\n" "${C_RED}${C_BOLD}" "${C_RESET}" "$*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Usage
# ---------------------------------------------------------------------------
usage() {
  cat <<'EOF'
Usage: ./scripts/release.sh [bump] [options]

Builds a Release version of PrintVault, increments version & build numbers,
runs unit tests, signs with Developer ID Application + Hardened Runtime,
packages (.dmg / .zip), and notarizes + staples via Apple notarytool.

Bump modes (default: patch):
  patch                  Bump patch version (1.0.0 -> 1.0.1) & build (+1)
  minor                  Bump minor version (1.0.0 -> 1.1.0) & build (+1)
  major                  Bump major version (1.0.0 -> 2.0.0) & build (+1)
  auto                   Infer major/minor/patch from commits since last v* tag
  build                  Keep marketing version, increment build number (+1)
  none                   Do not modify version or build numbers
  X.Y.Z                  Set explicit semantic version & increment build (+1)

Options:
  --build-number N       Set an explicit integer build number
  --format FMT           Distribution format: dmg, zip, or both (default: both)
  --arch ARCH            Build arch: universal, arm64, x86_64, or native
                         (default: universal)
  --output-dir DIR       Output directory for built artifacts (default: dist)
  --skip-tests           Skip running `swift test` (not recommended)
  --skip-notarize        Skip notarization (allows ad-hoc signing if no cert)
  --allow-dirty          Allow running with uncommitted git changes
  --commit               Commit version bump files after a successful release
  --tag                  Commit version bump and create git tag vX.Y.Z
  --dry-run              Preview planned version bump & steps without modifying
  -h, --help             Show this help message

Configuration (environment variables or gitignored .env.release in repo root):
  DEVELOPER_ID_APP       Signing identity, e.g.:
                         "Developer ID Application: Your Name (TEAMID1234)"
                         (auto-detected if exactly one is installed in Keychain)
  APPLE_TEAM_ID          10-char Apple Developer Team ID
                         (auto-extracted from DEVELOPER_ID_APP if omitted)

  Notarization credentials (choose ONE method):
    1) Keychain profile (recommended):
       NOTARY_KEYCHAIN_PROFILE="printvault-notary"
       Create once with:
         xcrun notarytool store-credentials "printvault-notary" \
           --apple-id "you@example.com" \
           --team-id "TEAMID1234" \
           --password "xxxx-xxxx-xxxx-xxxx"

    2) App Store Connect API Key (great for CI):
       ASC_KEY_PATH="/path/to/AuthKey_XXXXXXXXXX.p8"
       ASC_KEY_ID="XXXXXXXXXX"
       ASC_ISSUER_ID="xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"

    3) Apple ID + App-Specific Password:
       APPLE_ID="you@example.com"
       APPLE_TEAM_ID="TEAMID1234"
       APPLE_APP_PASSWORD="xxxx-xxxx-xxxx-xxxx"

Examples:
  ./scripts/release.sh                        # Patch bump, test, sign, notarize
  ./scripts/release.sh minor --tag            # Minor bump + commit & tag v1.1.0
  ./scripts/release.sh 2.0.0 --format dmg     # Explicit version, DMG only
  ./scripts/release.sh auto --dry-run         # Preview inferred SemVer bump
  ./scripts/release.sh none --skip-notarize   # Local Release test build only
EOF
}

# ---------------------------------------------------------------------------
# Cleanup & Rollback Trap
# ---------------------------------------------------------------------------
cleanup() {
  local exit_code=$?

  if [[ $exit_code -ne 0 && $VERSION_FILES_MODIFIED -eq 1 && $RELEASE_COMPLETED -eq 0 && -n "$BACKUP_DIR" && -d "$BACKUP_DIR" ]]; then
    warn "Release failed (exit $exit_code). Restoring modified version files..."
    cp "${BACKUP_DIR}/Info.plist" "$INFO_PLIST" 2>/dev/null || true
    cp "${BACKUP_DIR}/project.yml" "$PROJECT_YML" 2>/dev/null || true
    cp "${BACKUP_DIR}/project.pbxproj" "$PBXPROJ_FILE" 2>/dev/null || true
    cp "${BACKUP_DIR}/AboutView.swift" "$ABOUT_VIEW" 2>/dev/null || true
    ok "Version files restored."
  fi

  if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]]; then
    rm -rf "$WORK_DIR"
  fi
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Load Optional .env.release (without overriding already-exported env vars)
# ---------------------------------------------------------------------------
load_env_file() {
  local file="$1"
  [[ -f "$file" ]] || return 0

  local line key val
  while IFS= read -r line || [[ -n "$line" ]]; do
    # Trim leading whitespace
    line="${line#"${line%%[![:space:]]*}"}"
    # Skip blank lines and comments
    [[ -z "$line" || "$line" == \#* ]] && continue
    # Strip optional leading `export `
    line="${line#export }"
    [[ "$line" == *=* ]] || continue

    key="${line%%=*}"
    val="${line#*=}"

    # Trim whitespace around key
    key="${key%"${key##*[![:space:]]}"}"
    key="${key#"${key%%[![:space:]]*}"}"
    # Validate shell identifier
    [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue

    # Trim leading/trailing whitespace on val before quote stripping
    val="${val#"${val%%[![:space:]]*}"}"
    val="${val%"${val##*[![:space:]]}"}"

    # Strip matching surrounding single or double quotes
    if [[ "$val" == \"*\" && "$val" == *\" && ${#val} -ge 2 ]]; then
      val="${val:1:${#val}-2}"
    elif [[ "$val" == \'*\' && "$val" == *\' && ${#val} -ge 2 ]]; then
      val="${val:1:${#val}-2}"
    fi

    # Only set if not already set in environment
    if [[ -z "${!key+x}" ]]; then
      export "${key}=${val}"
    fi
  done < "$file"
}

# ---------------------------------------------------------------------------
# Argument Parsing
# ---------------------------------------------------------------------------
parse_args() {
  local bump_seen=0

  while [[ $# -gt 0 ]]; do
    case "$1" in
      patch|minor|major|auto|build|none)
        [[ $bump_seen -eq 0 ]] || die "Bump mode specified more than once ('$BUMP_MODE' and '$1')."
        BUMP_MODE="$1"
        bump_seen=1
        shift
        ;;
      --build-number)
        [[ $# -ge 2 ]] || die "--build-number requires an integer argument."
        EXPLICIT_BUILD_NUMBER="$2"
        [[ "$EXPLICIT_BUILD_NUMBER" =~ ^[0-9]+$ ]] || die "Invalid --build-number '$EXPLICIT_BUILD_NUMBER' (must be a positive integer)."
        shift 2
        ;;
      --format)
        [[ $# -ge 2 ]] || die "--format requires an argument: dmg, zip, or both."
        PACKAGE_FORMAT="$2"
        case "$PACKAGE_FORMAT" in
          dmg|zip|both) ;;
          *) die "Invalid --format '$PACKAGE_FORMAT'. Expected: dmg, zip, or both." ;;
        esac
        shift 2
        ;;
      --arch)
        [[ $# -ge 2 ]] || die "--arch requires an argument: universal, arm64, x86_64, or native."
        ARCH_MODE="$2"
        case "$ARCH_MODE" in
          universal|arm64|x86_64|native) ;;
          *) die "Invalid --arch '$ARCH_MODE'. Expected: universal, arm64, x86_64, or native." ;;
        esac
        shift 2
        ;;
      --output-dir)
        [[ $# -ge 2 ]] || die "--output-dir requires a directory path."
        OUTPUT_DIR="$2"
        shift 2
        ;;
      --skip-tests)
        SKIP_TESTS=1
        shift
        ;;
      --skip-notarize)
        SKIP_NOTARIZE=1
        shift
        ;;
      --allow-dirty)
        ALLOW_DIRTY=1
        shift
        ;;
      --commit)
        DO_COMMIT=1
        shift
        ;;
      --tag)
        DO_COMMIT=1
        DO_TAG=1
        shift
        ;;
      --dry-run)
        DRY_RUN=1
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      -*)
        die "Unknown option: $1 (run with --help for usage)"
        ;;
      *)
        if [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
          [[ $bump_seen -eq 0 ]] || die "Bump mode specified more than once ('$BUMP_MODE' and '$1')."
          BUMP_MODE="$1"
          bump_seen=1
          shift
        else
          die "Invalid argument '$1'. Expected patch|minor|major|auto|build|none or X.Y.Z."
        fi
        ;;
    esac
  done
}

# ---------------------------------------------------------------------------
# Version Helpers
# ---------------------------------------------------------------------------
read_current_versions() {
  [[ -f "$INFO_PLIST" ]] || die "Info.plist not found at $INFO_PLIST"

  CURRENT_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$INFO_PLIST")"
  CURRENT_BUILD="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$INFO_PLIST")"

  [[ "$CURRENT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
    || die "Current CFBundleShortVersionString '$CURRENT_VERSION' is not valid SemVer (X.Y.Z)."
  [[ "$CURRENT_BUILD" =~ ^[0-9]+$ ]] \
    || die "Current CFBundleVersion '$CURRENT_BUILD' is not an integer."
}

infer_bump_from_git() {
  local last_tag commits
  last_tag="$(git -C "$REPO_ROOT" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)"

  if [[ -n "$last_tag" ]]; then
    commits="$(git -C "$REPO_ROOT" log "${last_tag}..HEAD" --pretty=format:"%s%n%b" 2>/dev/null || true)"
  else
    commits="$(git -C "$REPO_ROOT" log --pretty=format:"%s%n%b" 2>/dev/null || true)"
  fi

  if printf "%s\n" "$commits" | grep -Eq '(^BREAKING CHANGE:|^[a-z]+(\([^)]+\))?!:)'; then
    echo "major"
  elif printf "%s\n" "$commits" | grep -Eq '^feat(\([^)]+\))?:'; then
    echo "minor"
  else
    echo "patch"
  fi
}

compute_target_versions() {
  local major minor patch effective_mode
  IFS='.' read -r major minor patch <<< "$CURRENT_VERSION"

  effective_mode="$BUMP_MODE"
  if [[ "$effective_mode" == "auto" ]]; then
    effective_mode="$(infer_bump_from_git)"
    info "Auto-detected SemVer bump from git history: ${effective_mode}"
  fi

  case "$effective_mode" in
    major)
      NEW_VERSION="$((major + 1)).0.0"
      NEW_BUILD="$((CURRENT_BUILD + 1))"
      ;;
    minor)
      NEW_VERSION="${major}.$((minor + 1)).0"
      NEW_BUILD="$((CURRENT_BUILD + 1))"
      ;;
    patch)
      NEW_VERSION="${major}.${minor}.$((patch + 1))"
      NEW_BUILD="$((CURRENT_BUILD + 1))"
      ;;
    build)
      NEW_VERSION="$CURRENT_VERSION"
      NEW_BUILD="$((CURRENT_BUILD + 1))"
      ;;
    none)
      NEW_VERSION="$CURRENT_VERSION"
      NEW_BUILD="$CURRENT_BUILD"
      ;;
    *)
      # Explicit X.Y.Z
      NEW_VERSION="$effective_mode"
      NEW_BUILD="$((CURRENT_BUILD + 1))"
      ;;
  esac

  if [[ -n "$EXPLICIT_BUILD_NUMBER" ]]; then
    NEW_BUILD="$EXPLICIT_BUILD_NUMBER"
  fi
}

backup_version_files() {
  BACKUP_DIR="${WORK_DIR}/version-backup"
  mkdir -p "$BACKUP_DIR"
  cp "$INFO_PLIST" "${BACKUP_DIR}/Info.plist"
  cp "$PROJECT_YML" "${BACKUP_DIR}/project.yml"
  cp "$PBXPROJ_FILE" "${BACKUP_DIR}/project.pbxproj"
  cp "$ABOUT_VIEW" "${BACKUP_DIR}/AboutView.swift"
}

apply_version_bump() {
  if [[ "$NEW_VERSION" == "$CURRENT_VERSION" && "$NEW_BUILD" == "$CURRENT_BUILD" ]]; then
    info "Version unchanged (${NEW_VERSION}, build ${NEW_BUILD})."
    return 0
  fi

  backup_version_files
  VERSION_FILES_MODIFIED=1

  # 1. Info.plist (in-place edit preserves key order & indentation, then lints XML)
  NEW_VERSION="$NEW_VERSION" NEW_BUILD="$NEW_BUILD" /usr/bin/perl -0777 -i -pe '
    s{(<key>CFBundleShortVersionString</key>\s*<string>)[^<]*(</string>)}{$1$ENV{NEW_VERSION}$2}s;
    s{(<key>CFBundleVersion</key>\s*<string>)[^<]*(</string>)}{$1$ENV{NEW_BUILD}$2}s;
  ' "$INFO_PLIST"
  /usr/bin/plutil -lint "$INFO_PLIST" >/dev/null

  # 2. project.yml
  NEW_VERSION="$NEW_VERSION" NEW_BUILD="$NEW_BUILD" /usr/bin/perl -i -pe '
    s/^(\s*MARKETING_VERSION:\s*)"[^"]*"/${1}"$ENV{NEW_VERSION}"/;
    s/^(\s*CURRENT_PROJECT_VERSION:\s*)"[^"]*"/${1}"$ENV{NEW_BUILD}"/;
  ' "$PROJECT_YML"

  # 3. PrintVault.xcodeproj/project.pbxproj
  NEW_VERSION="$NEW_VERSION" NEW_BUILD="$NEW_BUILD" /usr/bin/perl -i -pe '
    s/^(\s*MARKETING_VERSION\s*=\s*)"?[^";]+"?;/${1}$ENV{NEW_VERSION};/;
    s/^(\s*CURRENT_PROJECT_VERSION\s*=\s*)"?[^";]+"?;/${1}$ENV{NEW_BUILD};/;
  ' "$PBXPROJ_FILE"

  # 4. AboutView.swift fallback literals (used when launched via `swift run`)
  NEW_VERSION="$NEW_VERSION" NEW_BUILD="$NEW_BUILD" /usr/bin/perl -i -pe '
    s/(CFBundleShortVersionString"\)\s+as\?\s+String\)\s+\?\?\s+)"[^"]*"/${1}"$ENV{NEW_VERSION}"/;
    s/(CFBundleVersion"\)\s+as\?\s+String\)\s+\?\?\s+)"[^"]*"/${1}"$ENV{NEW_BUILD}"/;
  ' "$ABOUT_VIEW"

  # Verify updated Info.plist values
  local verify_ver verify_build
  verify_ver="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$INFO_PLIST")"
  verify_build="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$INFO_PLIST")"
  [[ "$verify_ver" == "$NEW_VERSION" && "$verify_build" == "$NEW_BUILD" ]] \
    || die "Version verification failed after update (got ${verify_ver} / ${verify_build})."

  ok "Updated version to ${NEW_VERSION} (build ${NEW_BUILD}) in Info.plist, project.yml, project.pbxproj, and AboutView.swift"
}

# ---------------------------------------------------------------------------
# Prerequisite, Signing & Notarization Validation
# ---------------------------------------------------------------------------
require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command '$1' not found in PATH."
}

check_git_state() {
  if ! git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    [[ $DO_COMMIT -eq 0 && $DO_TAG -eq 0 ]] || die "--commit / --tag requires a git repository."
    return 0
  fi

  if [[ $ALLOW_DIRTY -eq 0 ]]; then
    local dirty
    dirty="$(git -C "$REPO_ROOT" status --porcelain)"
    if [[ -n "$dirty" ]]; then
      die "Working tree has uncommitted changes. Commit/stash them or pass --allow-dirty."
    fi
  fi

  if [[ $DO_TAG -eq 1 ]]; then
    local tag_name="v${NEW_VERSION}"
    if git -C "$REPO_ROOT" rev-parse -q --verify "refs/tags/${tag_name}" >/dev/null 2>&1; then
      die "Git tag '${tag_name}' already exists."
    fi
  fi
}

resolve_signing_config() {
  SIGNING_IDENTITY="${DEVELOPER_ID_APP:-}"
  TEAM_ID="${APPLE_TEAM_ID:-}"
  USE_ADHOC_SIGNING=0

  if [[ -z "$SIGNING_IDENTITY" ]]; then
    local matches match_count
    matches="$(security find-identity -v -p codesigning 2>/dev/null \
      | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' \
      | awk '!seen[$0]++')"

    if [[ -n "$matches" ]]; then
      match_count="$(printf "%s\n" "$matches" | wc -l | tr -d ' ')"
    else
      match_count=0
    fi

    if [[ "$match_count" -eq 1 ]]; then
      SIGNING_IDENTITY="$matches"
      info "Auto-detected signing identity: ${SIGNING_IDENTITY}"
    elif [[ "$match_count" -gt 1 ]]; then
      if [[ $SKIP_NOTARIZE -eq 1 ]]; then
        warn "Multiple Developer ID Application identities found; falling back to ad-hoc signing because --skip-notarize was set."
        USE_ADHOC_SIGNING=1
      else
        printf "%sMultiple Developer ID Application certificates found:%s\n" "${C_YELLOW}" "${C_RESET}" >&2
        local identity_line
        while IFS= read -r identity_line; do
          printf "  %s\n" "$identity_line" >&2
        done <<< "$matches"
        die "Set DEVELOPER_ID_APP to choose the exact signing identity."
      fi
    else
      if [[ $SKIP_NOTARIZE -eq 1 ]]; then
        warn "No 'Developer ID Application' certificate found; using ad-hoc signing (--skip-notarize)."
        USE_ADHOC_SIGNING=1
      else
        die "No 'Developer ID Application' signing certificate found in Keychain. Install one from developer.apple.com or set DEVELOPER_ID_APP (or pass --skip-notarize for a local unsigned/ad-hoc build)."
      fi
    fi
  fi

  if [[ $USE_ADHOC_SIGNING -eq 0 ]]; then
    # Verify the requested identity actually exists in Keychain
    if ! security find-identity -v -p codesigning 2>/dev/null | grep -Fq "$SIGNING_IDENTITY"; then
      die "Signing identity '${SIGNING_IDENTITY}' was not found in Keychain."
    fi

    # Auto-extract 10-char Team ID from trailing "(TEAMID1234)" if not set
    if [[ -z "$TEAM_ID" ]]; then
      TEAM_ID="$(printf "%s" "$SIGNING_IDENTITY" | sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p')"
    fi
    [[ -n "$TEAM_ID" ]] || die "APPLE_TEAM_ID could not be inferred from '${SIGNING_IDENTITY}'. Set APPLE_TEAM_ID explicitly."
  fi
}

resolve_notary_auth() {
  NOTARY_AUTH_ARGS=()
  NOTARY_AUTH_DESC=""

  if [[ $SKIP_NOTARIZE -eq 1 ]]; then
    return 0
  fi

  if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
    NOTARY_AUTH_ARGS=(--keychain-profile "${NOTARY_KEYCHAIN_PROFILE}")
    NOTARY_AUTH_DESC="keychain profile '${NOTARY_KEYCHAIN_PROFILE}'"
  elif [[ -n "${ASC_KEY_PATH:-}" || -n "${ASC_KEY_ID:-}" || -n "${ASC_ISSUER_ID:-}" ]]; then
    [[ -n "${ASC_KEY_PATH:-}" && -f "${ASC_KEY_PATH}" ]] || die "ASC_KEY_PATH must point to a valid .p8 key file."
    [[ -n "${ASC_KEY_ID:-}" ]] || die "ASC_KEY_ID is required when using App Store Connect API Key auth."
    [[ -n "${ASC_ISSUER_ID:-}" ]] || die "ASC_ISSUER_ID is required when using App Store Connect API Key auth."
    NOTARY_AUTH_ARGS=(--key "${ASC_KEY_PATH}" --key-id "${ASC_KEY_ID}" --issuer "${ASC_ISSUER_ID}")
    NOTARY_AUTH_DESC="App Store Connect API Key (${ASC_KEY_ID})"
  elif [[ -n "${APPLE_ID:-}" || -n "${APPLE_APP_PASSWORD:-}" ]]; then
    [[ -n "${APPLE_ID:-}" ]] || die "APPLE_ID is required for Apple ID notarization."
    [[ -n "${APPLE_APP_PASSWORD:-}" ]] || die "APPLE_APP_PASSWORD is required for Apple ID notarization."
    [[ -n "${TEAM_ID:-}" ]] || die "APPLE_TEAM_ID is required for Apple ID notarization."
    NOTARY_AUTH_ARGS=(--apple-id "${APPLE_ID}" --team-id "${TEAM_ID}" --password "${APPLE_APP_PASSWORD}")
    NOTARY_AUTH_DESC="Apple ID (${APPLE_ID})"
  else
    cat >&2 <<'EOF'

Notarization credentials are not configured.
Configure ONE of the following in your environment or in .env.release:

  1) Keychain profile (recommended):
     xcrun notarytool store-credentials "printvault-notary" \
       --apple-id "you@example.com" \
       --team-id "TEAMID1234" \
       --password "xxxx-xxxx-xxxx-xxxx"
     export NOTARY_KEYCHAIN_PROFILE="printvault-notary"

  2) App Store Connect API Key:
     export ASC_KEY_PATH="/path/to/AuthKey_XXXXXXXXXX.p8"
     export ASC_KEY_ID="XXXXXXXXXX"
     export ASC_ISSUER_ID="xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"

  3) Apple ID + App-Specific Password:
     export APPLE_ID="you@example.com"
     export APPLE_TEAM_ID="TEAMID1234"
     export APPLE_APP_PASSWORD="xxxx-xxxx-xxxx-xxxx"

Or pass --skip-notarize to build without notarizing.
EOF
    exit 1
  fi
}

# ---------------------------------------------------------------------------
# Notarization Helper
# ---------------------------------------------------------------------------
json_extract() {
  local json="$1"
  local key="$2"
  printf "%s" "$json" | /usr/bin/plutil -extract "$key" raw -o - - 2>/dev/null || true
}

notarize_artifact() {
  local artifact="$1"
  local label="$2"
  local response status submission_id

  info "Submitting ${label} to Apple notary service (waiting for completion)..."
  set +e
  response="$(xcrun notarytool submit "$artifact" "${NOTARY_AUTH_ARGS[@]}" --wait --output-format json 2>&1)"
  local submit_rc=$?
  set -e

  submission_id="$(json_extract "$response" "id")"
  status="$(json_extract "$response" "status")"

  if [[ $submit_rc -ne 0 || "$status" != "Accepted" ]]; then
    warn "Notarization failed for ${label} (status: ${status:-unknown}, id: ${submission_id:-none})."
    printf "%s\n" "$response" >&2
    if [[ -n "$submission_id" ]]; then
      warn "Fetching detailed notarization log for submission ${submission_id}..."
      xcrun notarytool log "$submission_id" "${NOTARY_AUTH_ARGS[@]}" >&2 || true
    fi
    die "Notarization rejected or failed for ${label}."
  fi

  ok "Notarization accepted for ${label} (submission ID: ${submission_id})"
}

# ---------------------------------------------------------------------------
# Build, Sign, Verify, Package
# ---------------------------------------------------------------------------
run_tests() {
  if [[ $SKIP_TESTS -eq 1 ]]; then
    warn "Skipping unit tests (--skip-tests)."
    return 0
  fi

  step "Running unit tests (swift test)"
  (cd "$REPO_ROOT" && swift test)
  ok "All unit tests passed."
}

build_release_app() {
  step "Building Release binary (${APP_NAME}.app, arch: ${ARCH_MODE})"

  local derived_data="${WORK_DIR}/DerivedData"
  local xcode_args=(
    build
    -project "$PROJECT_FILE"
    -target "$APP_NAME"
    -configuration Release
    -derivedDataPath "$derived_data"
    "MARKETING_VERSION=${NEW_VERSION}"
    "CURRENT_PROJECT_VERSION=${NEW_BUILD}"
  )

  case "$ARCH_MODE" in
    universal)
      xcode_args+=(ONLY_ACTIVE_ARCH=NO "ARCHS=arm64 x86_64")
      ;;
    arm64)
      xcode_args+=(ONLY_ACTIVE_ARCH=NO "ARCHS=arm64")
      ;;
    x86_64)
      xcode_args+=(ONLY_ACTIVE_ARCH=NO "ARCHS=x86_64")
      ;;
    native)
      xcode_args+=(ONLY_ACTIVE_ARCH=YES)
      ;;
  esac

  if [[ $USE_ADHOC_SIGNING -eq 1 ]]; then
    xcode_args+=(
      CODE_SIGN_STYLE=Manual
      "DEVELOPMENT_TEAM="
      "CODE_SIGN_IDENTITY=-"
      ENABLE_HARDENED_RUNTIME=NO
      "OTHER_CODE_SIGN_FLAGS="
    )
  else
    xcode_args+=(
      CODE_SIGN_STYLE=Manual
      "DEVELOPMENT_TEAM=${TEAM_ID}"
      "CODE_SIGN_IDENTITY=${SIGNING_IDENTITY}"
      ENABLE_HARDENED_RUNTIME=YES
      "OTHER_CODE_SIGN_FLAGS=--timestamp"
    )
  fi

  xcodebuild "${xcode_args[@]}"

  local built_app="${derived_data}/Build/Products/Release/${APP_NAME}.app"
  local built_dsym="${derived_data}/Build/Products/Release/${APP_NAME}.app.dSYM"

  [[ -d "$built_app" ]] || die "Expected built app at '${built_app}', but it was not found."

  mkdir -p "$OUTPUT_DIR"
  FINAL_APP="${OUTPUT_DIR}/${APP_NAME}.app"
  rm -rf "$FINAL_APP"
  ditto "$built_app" "$FINAL_APP"

  if [[ -d "$built_dsym" ]]; then
    FINAL_DSYM_ZIP="${OUTPUT_DIR}/${APP_NAME}-${NEW_VERSION}-dSYM.zip"
    rm -f "$FINAL_DSYM_ZIP"
    ditto -c -k --keepParent "$built_dsym" "$FINAL_DSYM_ZIP"
    ok "Archived dSYM symbols: ${FINAL_DSYM_ZIP}"
  else
    FINAL_DSYM_ZIP=""
  fi

  # Verify embedded version & architecture
  local bundled_ver bundled_build arch_info
  bundled_ver="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${FINAL_APP}/Contents/Info.plist")"
  bundled_build="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "${FINAL_APP}/Contents/Info.plist")"
  [[ "$bundled_ver" == "$NEW_VERSION" && "$bundled_build" == "$NEW_BUILD" ]] \
    || die "Built app Info.plist version mismatch: expected ${NEW_VERSION} (${NEW_BUILD}), got ${bundled_ver} (${bundled_build})."

  arch_info="$(lipo -info "${FINAL_APP}/Contents/MacOS/${APP_NAME}" 2>/dev/null || true)"
  ok "Built ${FINAL_APP} — v${bundled_ver} (build ${bundled_build})"
  [[ -n "$arch_info" ]] && info "${arch_info}"
}

verify_app_signature() {
  step "Verifying code signature"
  codesign --verify --deep --strict --verbose=2 "$FINAL_APP"

  if [[ $USE_ADHOC_SIGNING -eq 0 ]]; then
    local sign_details
    sign_details="$(codesign -dvv "$FINAL_APP" 2>&1)"

    if ! printf "%s\n" "$sign_details" | grep -Eq 'flags=.*runtime'; then
      die "Hardened Runtime flag is missing from ${FINAL_APP} signature."
    fi
    if ! printf "%s\n" "$sign_details" | grep -Eq '^Timestamp='; then
      die "Secure timestamp is missing from ${FINAL_APP} signature."
    fi
    ok "Code signature verified (Developer ID + Hardened Runtime + Timestamp)."
  else
    ok "Ad-hoc code signature verified."
  fi
}

notarize_and_staple_app() {
  if [[ $SKIP_NOTARIZE -eq 1 ]]; then
    warn "Skipping notarization (--skip-notarize)."
    return 0
  fi

  step "Notarizing and stapling ${APP_NAME}.app"
  local tmp_zip="${WORK_DIR}/${APP_NAME}-${NEW_VERSION}-notary.zip"
  ditto -c -k --keepParent "$FINAL_APP" "$tmp_zip"

  notarize_artifact "$tmp_zip" "${APP_NAME}.app"

  info "Stapling notarization ticket to ${APP_NAME}.app..."
  xcrun stapler staple "$FINAL_APP"
  xcrun stapler validate "$FINAL_APP"

  info "Checking Gatekeeper assessment..."
  spctl --assess --type execute --verbose=4 "$FINAL_APP"
  ok "${APP_NAME}.app is notarized, stapled, and passes Gatekeeper."
}

package_artifacts() {
  step "Packaging release artifacts (format: ${PACKAGE_FORMAT})"
  PRODUCED_ARTIFACTS=()

  if [[ "$PACKAGE_FORMAT" == "zip" || "$PACKAGE_FORMAT" == "both" ]]; then
    FINAL_ZIP="${OUTPUT_DIR}/${APP_NAME}-${NEW_VERSION}.zip"
    rm -f "$FINAL_ZIP"
    ditto -c -k --keepParent "$FINAL_APP" "$FINAL_ZIP"
    PRODUCED_ARTIFACTS+=("$FINAL_ZIP")
    ok "Created ZIP: ${FINAL_ZIP}"
  fi

  if [[ "$PACKAGE_FORMAT" == "dmg" || "$PACKAGE_FORMAT" == "both" ]]; then
    FINAL_DMG="${OUTPUT_DIR}/${APP_NAME}-${NEW_VERSION}.dmg"
    rm -f "$FINAL_DMG"

    local dmg_stage="${WORK_DIR}/dmg-stage"
    mkdir -p "$dmg_stage"
    ditto "$FINAL_APP" "${dmg_stage}/${APP_NAME}.app"
    ln -s /Applications "${dmg_stage}/Applications"

    info "Creating compressed DMG image..."
    hdiutil create \
      -volname "${APP_NAME} ${NEW_VERSION}" \
      -srcfolder "$dmg_stage" \
      -ov \
      -format UDZO \
      -imagekey zlib-level=9 \
      "$FINAL_DMG" >/dev/null

    if [[ $USE_ADHOC_SIGNING -eq 0 ]]; then
      info "Signing DMG with Developer ID..."
      codesign --force --sign "$SIGNING_IDENTITY" --timestamp "$FINAL_DMG"
      codesign --verify --verbose=2 "$FINAL_DMG"
    fi

    if [[ $SKIP_NOTARIZE -eq 0 ]]; then
      notarize_artifact "$FINAL_DMG" "${APP_NAME}-${NEW_VERSION}.dmg"
      info "Stapling notarization ticket to DMG..."
      xcrun stapler staple "$FINAL_DMG"
      xcrun stapler validate "$FINAL_DMG"
      info "Checking Gatekeeper assessment on DMG..."
      spctl --assess --type open --context context:primary-signature --verbose=4 "$FINAL_DMG"
    fi

    PRODUCED_ARTIFACTS+=("$FINAL_DMG")
    ok "Created DMG: ${FINAL_DMG}"
  fi

  if [[ -n "${FINAL_DSYM_ZIP:-}" && -f "${FINAL_DSYM_ZIP}" ]]; then
    PRODUCED_ARTIFACTS+=("$FINAL_DSYM_ZIP")
  fi

  # Write SHA-256 checksums
  if [[ ${#PRODUCED_ARTIFACTS[@]} -gt 0 ]]; then
    CHECKSUM_FILE="${OUTPUT_DIR}/${APP_NAME}-${NEW_VERSION}-SHA256SUMS.txt"
    (
      cd "$OUTPUT_DIR"
      local basenames=()
      local f
      for f in "${PRODUCED_ARTIFACTS[@]}"; do
        basenames+=("$(basename "$f")")
      done
      shasum -a 256 "${basenames[@]}" > "$CHECKSUM_FILE"
    )
    ok "Wrote SHA-256 checksums: ${CHECKSUM_FILE}"
  fi
}

finalize_git() {
  if [[ $DO_COMMIT -eq 0 && $DO_TAG -eq 0 ]]; then
    return 0
  fi

  step "Committing release version bump"
  if [[ $VERSION_FILES_MODIFIED -eq 1 ]]; then
    git -C "$REPO_ROOT" add "$INFO_PLIST" "$PROJECT_YML" "$PBXPROJ_FILE" "$ABOUT_VIEW"
    git -C "$REPO_ROOT" commit -m "chore(release): bump version to v${NEW_VERSION} (build ${NEW_BUILD})"
    ok "Committed version bump."
  else
    info "No version files changed; skipping commit."
  fi

  if [[ $DO_TAG -eq 1 ]]; then
    local tag_name="v${NEW_VERSION}"
    git -C "$REPO_ROOT" tag -a "$tag_name" -m "Release ${APP_NAME} ${tag_name} (build ${NEW_BUILD})"
    ok "Created annotated tag ${tag_name}."
  fi
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
main() {
  load_env_file "$ENV_FILE"
  parse_args "$@"

  # Resolve OUTPUT_DIR to an absolute path
  if [[ "$OUTPUT_DIR" != /* ]]; then
    OUTPUT_DIR="${REPO_ROOT}/${OUTPUT_DIR}"
  fi

  step "Validating environment & release plan"
  require_cmd xcodebuild
  require_cmd xcrun
  require_cmd codesign
  require_cmd ditto
  require_cmd hdiutil
  require_cmd lipo
  require_cmd shasum
  require_cmd /usr/libexec/PlistBuddy
  require_cmd /usr/bin/plutil
  require_cmd /usr/bin/perl
  [[ $SKIP_TESTS -eq 1 ]] || require_cmd swift

  read_current_versions
  compute_target_versions
  check_git_state

  if [[ $DRY_RUN -eq 0 ]]; then
    resolve_signing_config
    resolve_notary_auth
  else
    # In dry-run, show what signing/notary env is configured without failing hard
    SIGNING_IDENTITY="${DEVELOPER_ID_APP:-<auto-detect Developer ID Application>}"
    TEAM_ID="${APPLE_TEAM_ID:-<auto-detect from certificate>}"
    if [[ $SKIP_NOTARIZE -eq 1 ]]; then
      NOTARY_AUTH_DESC="skipped (--skip-notarize)"
    elif [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
      NOTARY_AUTH_DESC="keychain profile '${NOTARY_KEYCHAIN_PROFILE}'"
    elif [[ -n "${ASC_KEY_PATH:-}" ]]; then
      NOTARY_AUTH_DESC="App Store Connect API Key (${ASC_KEY_ID:-unset})"
    elif [[ -n "${APPLE_ID:-}" ]]; then
      NOTARY_AUTH_DESC="Apple ID (${APPLE_ID})"
    else
      NOTARY_AUTH_DESC="<not configured>"
    fi
  fi

  info "Current version : ${CURRENT_VERSION} (build ${CURRENT_BUILD})"
  info "Target version  : ${NEW_VERSION} (build ${NEW_BUILD})"
  info "Architecture    : ${ARCH_MODE}"
  info "Format          : ${PACKAGE_FORMAT}"
  info "Output dir      : ${OUTPUT_DIR}"
  info "Signing         : $([[ ${USE_ADHOC_SIGNING:-0} -eq 1 ]] && echo "ad-hoc (-)" || echo "${SIGNING_IDENTITY} (Team: ${TEAM_ID})")"
  info "Notarization    : $([[ $SKIP_NOTARIZE -eq 1 ]] && echo "disabled (--skip-notarize)" || echo "enabled via ${NOTARY_AUTH_DESC}")"
  info "Tests           : $([[ $SKIP_TESTS -eq 1 ]] && echo "skipped" || echo "swift test")"
  info "Git commit/tag  : commit=$([[ $DO_COMMIT -eq 1 ]] && echo yes || echo no), tag=$([[ $DO_TAG -eq 1 ]] && echo yes || echo no)"

  if [[ $DRY_RUN -eq 1 ]]; then
    printf "\n%sDry run complete — no files were modified and nothing was built or submitted.%s\n" "${C_YELLOW}${C_BOLD}" "${C_RESET}"
    exit 0
  fi

  WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/${APP_NAME}-release.XXXXXX")"

  step "Updating version numbers"
  apply_version_bump

  run_tests
  build_release_app
  verify_app_signature
  notarize_and_staple_app
  package_artifacts
  finalize_git

  RELEASE_COMPLETED=1

  printf "\n%s============================================================%s\n" "${C_GREEN}${C_BOLD}" "${C_RESET}"
  printf "%s  %s v%s (build %s) release complete!%s\n" "${C_GREEN}${C_BOLD}" "$APP_NAME" "$NEW_VERSION" "$NEW_BUILD" "${C_RESET}"
  printf "%s============================================================%s\n" "${C_GREEN}${C_BOLD}" "${C_RESET}"
  printf "  App bundle : %s\n" "$FINAL_APP"
  if [[ ${#PRODUCED_ARTIFACTS[@]} -gt 0 ]]; then
    for artifact in "${PRODUCED_ARTIFACTS[@]}"; do
      printf "  Artifact   : %s\n" "$artifact"
    done
  fi
  if [[ -n "${CHECKSUM_FILE:-}" ]]; then
    printf "  Checksums  : %s\n" "$CHECKSUM_FILE"
  fi
  if [[ $VERSION_FILES_MODIFIED -eq 1 && $DO_COMMIT -eq 0 ]]; then
    printf "\n  %sNext step (optional): commit & tag the version bump:%s\n" "${C_DIM}" "${C_RESET}"
    printf "    git add Sources/PrintVault/App/Info.plist project.yml PrintVault.xcodeproj/project.pbxproj Sources/PrintVault/Views/AboutView.swift\n"
    printf "    git commit -m \"chore(release): bump version to v%s (build %s)\"\n" "$NEW_VERSION" "$NEW_BUILD"
    printf "    git tag -a \"v%s\" -m \"Release PrintVault v%s (build %s)\"\n" "$NEW_VERSION" "$NEW_VERSION" "$NEW_BUILD"
  fi
}

main "$@"
