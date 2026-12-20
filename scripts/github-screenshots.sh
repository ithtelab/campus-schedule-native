#!/usr/bin/env bash
set -euo pipefail

# Normal runs require iOS 27+. An older simulator is opt-in and isolated from signing.
case "${1:-}" in
  --boot-only) : "${GITHUB_ENV:?--boot-only requires a GitHub Actions environment file}" ;;
  "") ;;
  *) echo "Expected no arguments or --boot-only" >&2; exit 1 ;;
esac
devices_file=$(mktemp)
trap 'rm -f "$devices_file"' EXIT
xcrun simctl list devices available --json > "$devices_file"
simulator_id=$(node -e '
const fs = require("fs");
const devices = JSON.parse(fs.readFileSync(process.argv[1], "utf8")).devices;
const target = process.env.CAMPUS_UI_RUNTIME || "ios27";
if (!["ios26","ios27"].includes(target)) throw new Error("Unsupported simulator configuration");
const candidates = Object.entries(devices)
  .filter(([runtime]) => {
    const major = Number(runtime.match(/\.iOS-(\d+)/)?.[1]);
    return target === "ios26" ? major === 26 : major >= 27;
  })
  .sort(([a],[b]) => b.localeCompare(a, "en", {numeric: true}))
  .flatMap(([runtime, items]) => items.map(item => ({...item, runtime})))
  .filter(item => item.name.startsWith("iPhone") && item.isAvailable);
const selected = candidates.find(item => item.name === "iPhone 17") ?? candidates[0];
if (!selected) throw new Error("No iPhone simulator matching " + target);
console.error("Selected", selected.name, selected.runtime);
process.stdout.write(selected.udid);
' "$devices_file")
if [[ "${1:-}" == --boot-only ]]; then
  echo "CAMPUS_SIMULATOR_ID=$simulator_id" >> "$GITHUB_ENV"
else
  trap 'rm -f "$devices_file"; xcrun simctl shutdown "$simulator_id" >/dev/null 2>&1 || true' EXIT
fi
xcrun simctl boot "$simulator_id"
xcrun simctl bootstatus "$simulator_id" -b
if [[ "${1:-}" == --boot-only ]]; then exit 0; fi
CAMPUS_SIMULATOR_READY=1 bash scripts/capture-ui.sh
