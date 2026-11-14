# Shared at build time; no helper is installed on the target.
update_auxkc() {
    local major work kext identifier version member_path duplicate added
    major=$(/usr/bin/sw_vers -productVersion)
    major=${major%%.*}
    /bin/mkdir -p /Library/KernelCollections
    work=$(/usr/bin/mktemp -d /Library/KernelCollections/.WhateverXe.XXXXXX)
    trap "/bin/rm -rf -- '$work'" EXIT
    # A collection can also contain registered bundles outside the local root,
    # for example Apple device support under /Library/Apple/System/Library.
    # Keep those explicit inputs rather than silently dropping them on upgrade.
    : > "$work/preserved.tsv"
    if [ -f /Library/KernelCollections/AuxiliaryKernelExtensions.kc ]; then
        /usr/bin/kmutil inspect \
            -A /Library/KernelCollections/AuxiliaryKernelExtensions.kc \
            -B /System/Library/KernelCollections/BootKernelExtensions.kc \
            -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
            -V release --no-variant-extension --show-extension-info > "$work/before.txt"
        /usr/bin/awk -F '\t' '
            /^auxiliary kext collection at / { auxiliary=1; found=1; next }
            /^(boot|system) kernel collection at / { auxiliary=0 }
            auxiliary && index($0, "\t") {
                if (NF < 3 || $1 == "" || $2 == "" || $3 == "") exit 2
                if (index($3, "/Library/Extensions/") != 1) print $1 "\t" $2 "\t" $3
            }
            END { if (!found) exit 3 }
        ' "$work/before.txt" > "$work/preserved.tsv"
    fi
    local args=(create -n aux -x -z -V release -r /Library/Extensions)
    if [ "$major" -ge 13 ]; then args+=(--allow-missing-kdk); fi
    for kext in /Library/Extensions/*.kext; do
        [ -d "$kext" ] && args+=(-p "$kext")
    done
    # A sentinel keeps iteration safe with macOS bash 3.2 and nounset.
    local additional=("")
    while IFS=$'\t' read -r identifier version member_path; do
        [ -n "$identifier" ] || continue
        case "$member_path" in
            /*.kext) ;;
            *) echo "Invalid existing AuxKC member path: $member_path" >&2; return 1 ;;
        esac
        [ -d "$member_path" ] || {
            echo "Existing AuxKC member is unavailable: $member_path" >&2
            return 1
        }
        duplicate=false
        for added in "${additional[@]}"; do
            [ "$added" != "$member_path" ] || duplicate=true
        done
        if ! $duplicate; then
            additional+=("$member_path")
            args+=(-p "$member_path")
        fi
    done < "$work/preserved.tsv"
    /usr/bin/kmutil "${args[@]}" \
        -B /System/Library/KernelCollections/BootKernelExtensions.kc \
        -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
        -A "$work/AuxiliaryKernelExtensions.kc" --no-authentication
    if [ -s "$work/preserved.tsv" ]; then
        /usr/bin/kmutil inspect -A "$work/AuxiliaryKernelExtensions.kc" \
            -B /System/Library/KernelCollections/BootKernelExtensions.kc \
            -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
            -V release --no-variant-extension --show-extension-info > "$work/after.txt"
        while IFS=$'\t' read -r identifier version member_path; do
            [ -n "$identifier" ] || continue
            /usr/bin/awk -F '\t' -v expected_id="$identifier" -v expected_version="$version" '
                /^auxiliary kext collection at / { auxiliary=1; next }
                /^(boot|system) kernel collection at / { auxiliary=0 }
                auxiliary && $1 == expected_id && $2 == expected_version { found=1 }
                END { exit !found }
            ' "$work/after.txt" || {
                echo "Candidate AuxKC omits existing member: $identifier $version" >&2
                return 1
            }
        done < "$work/preserved.tsv"
    fi
    /bin/chmod 0644 "$work/AuxiliaryKernelExtensions.kc"
    /bin/mv -f "$work/AuxiliaryKernelExtensions.kc" /Library/KernelCollections/AuxiliaryKernelExtensions.kc
    /bin/rm -rf "$work"
    trap - EXIT
}
