#!/bin/bash
set -euo pipefail

# ============================================================
# YKOCFramework XCFramework Builder
#
# Builds a universal XCFramework for iOS device (arm64) and
# simulator (arm64 + x86_64), then packages for distribution.
# The framework is mixed Objective-C / Swift: Swift slices are
# built with library evolution and verified before packaging.
# ============================================================

readonly PROJECT_NAME="YKOCFramework"
readonly SCHEME_NAME="YKOCFramework"
readonly PROJECT_PATH="./${PROJECT_NAME}.xcodeproj"
readonly BUILD_DIR="./build"
readonly OUTPUT_DIR="./XCFramework"
readonly DERIVED_DATA="${BUILD_DIR}/DerivedData"

# ---- terminal colors ----
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly CYAN='\033[0;36m'
readonly NC='\033[0m'

declare START_TIME

# ============================================================
# Logging helpers
# ============================================================

_timestamp() { date "+%H:%M:%S"; }

log_info()    { printf "${CYAN}[%s] INFO${NC}  %s\n" "$(_timestamp)" "$*"; }
log_success() { printf "${GREEN}[%s] OK${NC}    %s\n" "$(_timestamp)" "$*"; }
log_warn()    { printf "${YELLOW}[%s] WARN${NC}  %s\n" "$(_timestamp)" "$*" >&2; }
log_error()   { printf "${RED}[%s] ERROR${NC} %s\n" "$(_timestamp)" "$*" >&2; }

# ============================================================
# Cleanup — guaranteed to run on exit
# ============================================================

cleanup() {
    local code=$?
    if [ -d "${BUILD_DIR}" ]; then
        rm -rf "${BUILD_DIR}"
    fi
    if [ $code -ne 0 ]; then
        echo ""
        log_error "Build failed (exit code ${code})"
    fi
    exit $code
}

trap cleanup EXIT INT TERM

# ============================================================
# Pre-flight validation
# ============================================================

validate_prerequisites() {
    local missing=0

    log_info "Checking environment..."

    if ! command -v xcodebuild &>/dev/null; then
        log_error "xcodebuild not found — install Xcode or Xcode CLT"
        missing=1
    fi

    if [ ! -d "${PROJECT_PATH}" ]; then
        log_error "Project not found at ${PROJECT_PATH}"
        missing=1
    fi

    if ! xcodebuild -project "${PROJECT_PATH}" -list 2>/dev/null | grep -qF "${SCHEME_NAME}"; then
        log_error "Scheme '${SCHEME_NAME}' not found in project"
        missing=1
    fi

    if [ $missing -ne 0 ]; then
        exit 1
    fi

    log_success "Environment ready"
}

# ============================================================
# Build for a single SDK
# ============================================================

build_for_sdk() {
    local sdk="$1"      # iphoneos | iphonesimulator
    local label="$2"    # human-readable label

    log_info "Building ${label}..."

    # BUILD_LIBRARY_FOR_DISTRIBUTION emits the .swiftinterface that Swift
    # consumers need; the framework must not embed the Swift runtime.
    xcodebuild build \
        -project "${PROJECT_PATH}" \
        -scheme "${SCHEME_NAME}" \
        -configuration Release \
        -sdk "${sdk}" \
        -derivedDataPath "${DERIVED_DATA}" \
        SKIP_INSTALL=NO \
        BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
        ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES=NO \
        ONLY_ACTIVE_ARCH=NO \
        CODE_SIGNING_ALLOWED=NO

    log_success "${label} build finished"
}

# Resolve the framework path xcodebuild produced for a given SDK
framework_path_for_sdk() {
    local sdk="$1"
    echo "${DERIVED_DATA}/Build/Products/Release-${sdk}/${PROJECT_NAME}.framework"
}

# ============================================================
# Framework integrity check
# ============================================================

verify_framework() {
    local fw="$1"
    local label="$2"
    shift 2
    local arch

    log_info "Verifying ${label} framework..."

    if [ ! -d "${fw}" ]; then
        log_error "Framework bundle missing: ${fw}"
        exit 1
    fi

    local binary="${fw}/${PROJECT_NAME}"
    if [ ! -f "${binary}" ]; then
        log_error "Binary missing inside framework: ${binary}"
        exit 1
    fi

    local filetype
    filetype=$(file -b "${binary}")
    if ! echo "${filetype}" | grep -q "Mach-O.*dynamically linked shared library"; then
        log_error "Binary is not a Mach-O dynamic library: ${filetype}"
        exit 1
    fi

    if [ ! -f "${fw}/Info.plist" ]; then
        log_error "Info.plist missing in framework"
        exit 1
    fi

    for arch in "$@"; do
        if ! lipo -verify_arch "${arch}" "${binary}" >/dev/null 2>&1; then
            log_error "${label} binary is missing architecture: ${arch}"
            exit 1
        fi
    done

    local size
    size=$(wc -c < "${binary}" | tr -d ' ')
    log_success "${label} framework OK (binary: ${size} bytes)"
}

# A distributed framework that contains Swift must ship its Swift module and a
# .swiftinterface (library evolution), and its module map must expose the public
# umbrella header. Catch regressions here instead of in a consuming app.
verify_swift_module() {
    local fw="$1"
    local label="$2"
    local module_dir="${fw}/Modules/${PROJECT_NAME}.swiftmodule"
    local modulemap="${fw}/Modules/module.modulemap"

    log_info "Verifying ${label} Swift module..."

    if [ ! -d "${module_dir}" ]; then
        log_error "Swift module directory missing: ${module_dir}"
        exit 1
    fi

    local interfaces
    interfaces=$(find "${module_dir}" -maxdepth 1 -name '*.swiftinterface' | wc -l | tr -d ' ')
    if [ "${interfaces}" -eq 0 ]; then
        log_error "No .swiftinterface in ${module_dir} — BUILD_LIBRARY_FOR_DISTRIBUTION=YES is required"
        exit 1
    fi

    if [ ! -f "${modulemap}" ] || ! grep -q "umbrella header \"${PROJECT_NAME}.h\"" "${modulemap}"; then
        log_error "Module map does not expose umbrella header ${PROJECT_NAME}.h: ${modulemap}"
        exit 1
    fi

    log_success "${label} Swift module OK (${interfaces} swiftinterface files)"
}

# ============================================================
# XCFramework packaging
# ============================================================

package_xcframework() {
    local device_fw="$1"
    local sim_fw="$2"
    local output="$3"

    log_info "Packaging XCFramework..."

    rm -rf "${output}"

    xcodebuild -create-xcframework \
        -framework "${device_fw}" \
        -framework "${sim_fw}" \
        -output "${output}"

    if [ ! -d "${output}" ] || [ ! -f "${output}/Info.plist" ]; then
        log_error "XCFramework creation failed — output missing or incomplete"
        exit 1
    fi

    log_success "XCFramework packaged"
}

# ============================================================
# Main
# ============================================================

main() {
    START_TIME=$(date +%s)

    echo ""
    echo "=========================================="
    echo "  ${PROJECT_NAME} XCFramework Builder"
    echo "=========================================="
    echo ""

    # 1. validate
    validate_prerequisites

    # 2. clean previous outputs (keep build dir for trap cleanup at end)
    if [ -d "${OUTPUT_DIR}" ]; then
        log_info "Removing previous XCFramework output..."
        rm -rf "${OUTPUT_DIR}"
    fi

    # 3. build device (arm64)
    build_for_sdk "iphoneos" "Device (arm64)"
    local device_fw
    device_fw=$(framework_path_for_sdk "iphoneos")
    verify_framework "${device_fw}" "Device" arm64
    verify_swift_module "${device_fw}" "Device"

    # 4. build simulator (arm64 + x86_64)
    build_for_sdk "iphonesimulator" "Simulator (arm64, x86_64)"
    local sim_fw
    sim_fw=$(framework_path_for_sdk "iphonesimulator")
    verify_framework "${sim_fw}" "Simulator" arm64 x86_64
    verify_swift_module "${sim_fw}" "Simulator"

    # 5. package
    mkdir -p "${OUTPUT_DIR}"
    local output
    output="${OUTPUT_DIR}/${PROJECT_NAME}.xcframework"
    package_xcframework "${device_fw}" "${sim_fw}" "${output}"

    # 6. summary
    local elapsed
    elapsed=$(($(date +%s) - START_TIME))

    echo ""
    echo "=========================================="
    log_success "Done in ${elapsed}s"
    echo ""
    echo "  Output  ${output}"
    echo "=========================================="
    echo ""
}

main "$@"
