#!/bin/zsh
set -euo pipefail
setopt extendedglob

# Local packaging produces a single arm64 extension. Importing the symbol is
# insufficient: dyld must actually enter Foundation's extension service stub.
binary="${1:?Pass the path to the WidgetKit extension executable}"
arch="${2:-arm64}"
layout="$(xcrun otool -arch "$arch" -l "$binary")"
text_address="$(awk '$1 == "segname" { text = ($2 == "__TEXT") }
                      text && $1 == "vmaddr" { print $2; exit }' <<< "$layout")"
entry_offset="$(awk '$1 == "cmd" { main = ($2 == "LC_MAIN") }
                      main && $1 == "entryoff" { print $2; exit }' <<< "$layout")"
[[ "$text_address" == 0x[[:xdigit:]]## && "$entry_offset" == <-> ]] || {
    echo "Missing WidgetKit executable layout." >&2
    exit 1
}
entry="$(printf '0x%016x' "$((text_address + entry_offset))")"
if ! xcrun otool -arch "$arch" -Iv "$binary" | awk -v address="$entry" '
    function normalized(value) {
        value = tolower(value)
        sub(/^0x/, "", value)
        sub(/^0+/, "", value)
        return "hex-" value
    }
    $NF == "_NSExtensionMain" && normalized($1) == normalized(address) { found = 1 }
    END { exit !found }'; then
    echo "WidgetKit entry at $entry does not resolve to _NSExtensionMain." >&2
    exit 1
fi
echo "Verified WidgetKit extension entry point ($arch)."
