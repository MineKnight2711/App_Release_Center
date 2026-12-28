#!/usr/bin/env bash
# Automatically declares ITSAppUsesNonExemptEncryption = false in iOS Info.plist
# for Flutter/iOS projects that haven't declared export compliance yet, preventing
# Apple TestFlight "Missing Compliance" holds.
#
# Never overwrites an existing ITSAppUsesNonExemptEncryption declaration.
#
# Usage:
#   bash tool/fix_ios_missing_compliance.sh /path/to/project [more/projects...]
#   bash tool/fix_ios_missing_compliance.sh --scan /path/to/workspace
#   bash tool/fix_ios_missing_compliance.sh --dry-run --scan /path/to/workspace
set -euo pipefail

KEY="ITSAppUsesNonExemptEncryption"
DRY_RUN=0
SCAN_ROOTS=()
PROJECT_PATHS=()

usage() {
  cat <<'EOF'
Usage:
  fix_ios_missing_compliance.sh [--dry-run] <project_dir> [project_dir...]
  fix_ios_missing_compliance.sh [--dry-run] --scan <root_dir> [--scan <root_dir>...]

Options:
  --dry-run       Check projects without modifying any Info.plist
  --scan <dir>    Recursively find Flutter/iOS projects (ios/Runner/Info.plist) under <dir>
  -h, --help      Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --scan)
      if [[ $# -lt 2 ]]; then
        echo "Error: --scan requires a directory path." >&2
        exit 2
      fi
      SCAN_ROOTS+=("$2")
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      PROJECT_PATHS+=("$1")
      shift
      ;;
  esac
done

if [[ ${#SCAN_ROOTS[@]} -eq 0 && ${#PROJECT_PATHS[@]} -eq 0 ]]; then
  PROJECT_PATHS+=("$PWD")
fi

TARGET_PLISTS=()

add_plist() {
  local plist="$1"
  [[ -f "$plist" ]] || return 0
  local existing
  for existing in "${TARGET_PLISTS[@]:-}"; do
    [[ "$existing" == "$plist" ]] && return 0
  done
  TARGET_PLISTS+=("$plist")
}

collect_project_plists() {
  local project_dir="$1"
  if [[ -f "$project_dir" && "$(basename "$project_dir")" == *.plist ]]; then
    add_plist "$project_dir"
    return 0
  fi
  local runner_dir="$project_dir/ios/Runner"
  [[ -d "$runner_dir" ]] || return 0
  [[ -f "$runner_dir/Info.plist" ]] && add_plist "$runner_dir/Info.plist"
  local candidate base lower
  for candidate in "$runner_dir"/*.plist; do
    [[ -f "$candidate" ]] || continue
    base="$(basename "$candidate")"
    lower="$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')"
    [[ "$lower" == "info.plist" ]] && continue
    [[ "$lower" == *googleservice* || "$lower" == *exportoptions* || "$lower" == *entitlements* || "$lower" == *privacyinfo* ]] && continue
    [[ "$lower" == info* || "$lower" == *info.plist ]] || continue
    if grep -qE 'CFBundleIdentifier|CFBundleShortVersionString|CFBundleExecutable' "$candidate" 2>/dev/null; then
      add_plist "$candidate"
    fi
  done
}

for dir in "${PROJECT_PATHS[@]:-}"; do
  collect_project_plists "$dir"
done

for root in "${SCAN_ROOTS[@]:-}"; do
  if [[ ! -d "$root" ]]; then
    echo "[SKIP] Directory not found: $root" >&2
    continue
  fi
  while IFS= read -r -d '' found; do
    collect_project_plists "$(cd "$(dirname "$found")/../.." && pwd)"
  done < <(
    find "$root" \
      \( -name build -o -name .dart_tool -o -name Pods -o -name .symlinks -o -name .git -o -name node_modules \) -prune -o \
      -type f -path '*/ios/Runner/Info.plist' -print0
  )
done

if [[ ${#TARGET_PLISTS[@]} -eq 0 ]]; then
  echo "No iOS Info.plist targets found."
  exit 0
fi

FIXED=0
ALREADY=0
ERRORS=0

patch_xml_with_python() {
  local plist="$1"
  python3 - "$plist" "$KEY" "$DRY_RUN" <<'PY'
import pathlib, re, sys, xml.etree.ElementTree as ET

plist_path = pathlib.Path(sys.argv[1])
key = sys.argv[2]
dry_run = sys.argv[3] == "1"

raw = plist_path.read_text(encoding="utf-8")
try:
    root = ET.fromstring(raw)
except ET.ParseError as exc:
    print(f"INVALID:{exc}", file=sys.stderr)
    sys.exit(2)

top_dict = root.find("dict")
if root.tag != "plist" or top_dict is None:
    print("INVALID:missing top-level <dict>", file=sys.stderr)
    sys.exit(2)

children = list(top_dict)
for idx, elem in enumerate(children):
    if elem.tag == "key" and (elem.text or "").strip() == key:
        val = children[idx + 1].tag if idx + 1 < len(children) else "unknown"
        print(f"EXISTS:{val}")
        sys.exit(0)

if dry_run:
    print("MISSING")
    sys.exit(0)

matches = list(re.finditer(r"([ \t]*)</dict>", raw, flags=re.IGNORECASE))
if not matches:
    print("INVALID:no closing </dict>", file=sys.stderr)
    sys.exit(2)

last = matches[-1]
newline = "\r\n" if "\r\n" in raw else "\n"
indent_match = re.search(r"^([ \t]+)<key>", raw, flags=re.MULTILINE)
indent = indent_match.group(1) if indent_match else "\t"
snippet = f"{indent}<key>{key}</key>{newline}{indent}<false/>{newline}"
prefix = raw[:last.start()]
lead = newline if prefix and not prefix.endswith(("\n", "\r")) else ""
updated = prefix + lead + snippet + raw[last.start():]
ET.fromstring(updated)

tmp = plist_path.with_suffix(plist_path.suffix + ".amc_tmp")
tmp.write_text(updated, encoding="utf-8")
tmp.replace(plist_path)
print("FIXED")
PY
}

for plist in "${TARGET_PLISTS[@]}"; do
  if [[ -x /usr/libexec/PlistBuddy ]] && head -c 8 "$plist" 2>/dev/null | grep -q 'bplist00'; then
    if current_val="$(/usr/libexec/PlistBuddy -c "Print :$KEY" "$plist" 2>/dev/null)"; then
      echo "[OK]    $plist ($KEY=$current_val)"
      ALREADY=$((ALREADY + 1))
    elif [[ "$DRY_RUN" -eq 1 ]]; then
      echo "[NEEDS] $plist (missing $KEY)"
      FIXED=$((FIXED + 1))
    else
      if /usr/libexec/PlistBuddy -c "Add :$KEY bool false" "$plist" >/dev/null \
        && /usr/bin/plutil -lint "$plist" >/dev/null; then
        echo "[FIXED] $plist (added $KEY=false)"
        FIXED=$((FIXED + 1))
      else
        echo "[ERROR] $plist (PlistBuddy failed)" >&2
        ERRORS=$((ERRORS + 1))
      fi
    fi
    continue
  fi

  if result="$(patch_xml_with_python "$plist")"; then
    case "$result" in
      EXISTS:*)
        echo "[OK]    $plist ($KEY=${result#EXISTS:})"
        ALREADY=$((ALREADY + 1))
        ;;
      MISSING)
        echo "[NEEDS] $plist (missing $KEY)"
        FIXED=$((FIXED + 1))
        ;;
      FIXED)
        if [[ -x /usr/bin/plutil ]]; then
          /usr/bin/plutil -lint "$plist" >/dev/null
        fi
        echo "[FIXED] $plist (added $KEY=false)"
        FIXED=$((FIXED + 1))
        ;;
    esac
  else
    echo "[ERROR] $plist" >&2
    ERRORS=$((ERRORS + 1))
  fi
done

echo "---"
if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "Dry-run complete: $FIXED missing, $ALREADY already declared, $ERRORS errors."
else
  echo "Done: $FIXED fixed, $ALREADY already declared, $ERRORS errors."
fi
[[ "$ERRORS" -eq 0 ]]
