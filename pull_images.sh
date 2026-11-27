#!/usr/bin/env bash
# pull_images.sh - pull the 15 images listed in images.csv and check them.
# Linux / macOS version of pull_images.ps1 (same steps, same pulled_digests.csv).
#
# Run it from a terminal, inside this folder:
#
#     bash pull_images.sh
#
# What it does:
#   1. checks that Docker is running and that you are allowed to use it
#   2. pulls every image in images.csv for linux/amd64
#   3. for images that have an expected digest in images.csv, checks that the
#      registry still serves exactly that image (MATCH / MISMATCH)
#   4. saves pulled_digests.csv (what was pulled, with digests) and prints a summary
#
# Pull only some images (ids from the first column of images.csv):
#
#     bash pull_images.sh --only redis-8.8.0,nginx-1.31.10
#
# Needs: bash, docker. For the digest check also: docker buildx, and python3 or jq.

set -u

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
csv="$here/images.csv"
out="$here/pulled_digests.csv"

if [ -t 1 ]; then
    RED=$'\e[31m'; GREEN=$'\e[32m'; YELLOW=$'\e[33m'; CYAN=$'\e[36m'; RESET=$'\e[0m'
else
    RED=''; GREEN=''; YELLOW=''; CYAN=''; RESET=''
fi
err() { echo "${RED}ERROR: $*${RESET}" >&2; exit 1; }

# ---- arguments ----------------------------------------------------------------
only=''
while [ $# -gt 0 ]; do
    case "$1" in
        --only|-Only|-o) [ $# -ge 2 ] || err "--only needs a list of ids, e.g. --only redis-8.8.0,nginx-1.31.10"
                         only="$2"; shift 2 ;;
        --only=*)        only="${1#*=}"; shift ;;
        -h|--help)       sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)               err "unknown option '$1' (use --only id1,id2 or --help)" ;;
    esac
done

# ---- 1. Docker available, running, usable? -------------------------------------
command -v docker >/dev/null 2>&1 || err 'the "docker" command was not found. Install Docker first.'
if ! os_type="$(docker info --format '{{.OSType}}' 2>&1)"; then
    case "$os_type" in
        *"permission denied"*)
            err "you are not allowed to use Docker. Either run: sudo bash pull_images.sh
       or add yourself to the docker group once: sudo usermod -aG docker \$USER  (then log out and back in)" ;;
        *)
            err "Docker is not running. Start it (Docker Desktop, or: sudo systemctl start docker) and run this again." ;;
    esac
fi
[ "$(echo "$os_type" | tr -d '[:space:]')" = "linux" ] || err "Docker is not in Linux-containers mode (reports '$os_type')."

# ---- 2. Which images? -------------------------------------------------------------
# columns 1 (id), 2 (image) and 6 (hub_amd64_digest) never contain commas, so cut is safe
mapfile -t rows < <(tail -n +2 "$csv" | tr -d '\r' | grep -v '^[[:space:]]*$' | cut -d, -f1,2,6)
[ "${#rows[@]}" -gt 0 ] || err "no images found in $csv"

selected=()
if [ -n "$only" ]; then
    IFS=',' read -r -a want <<< "$only"
    for w in "${want[@]}"; do
        w="$(echo "$w" | tr -d '[:space:]')"; [ -n "$w" ] || continue
        found=''
        for r in "${rows[@]}"; do [ "${r%%,*}" = "$w" ] && { selected+=("$r"); found=1; }; done
        [ -n "$found" ] || err "unknown id: $w. Use ids from the first column of images.csv."
    done
else
    selected=("${rows[@]}")
fi
total=${#selected[@]}
echo "${GREEN}Pulling $total image(s) for linux/amd64. The first run downloads several GB, so this can take a while.${RESET}"

# digest of the linux/amd64 entry in a registry index (JSON on stdin)
amd64_from_index() {
    if command -v python3 >/dev/null 2>&1; then
        python3 -c '
import json, sys
try:
    doc = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for m in doc.get("manifests") or []:
    p = m.get("platform") or {}
    if p.get("os") == "linux" and p.get("architecture") == "amd64":
        print(m.get("digest", "")); break'
    elif command -v jq >/dev/null 2>&1; then
        jq -r '[.manifests[]? | select(.platform.os == "linux" and .platform.architecture == "amd64") | .digest][0] // empty' 2>/dev/null
    else
        cat >/dev/null   # no JSON tool: cannot check
    fi
}

# ---- 3. Pull and check each image -------------------------------------------------
res_rows=(); summary=()
n_failed=0; n_mismatch=0; failed_ids=()
i=0
for r in "${selected[@]}"; do
    i=$((i + 1))
    IFS=',' read -r id image expected <<< "$r"
    echo
    echo "${CYAN}[$i/$total] $image${RESET}"

    if docker pull --platform linux/amd64 "$image"; then pulled=yes; else pulled=no; fi

    repo_digest=''
    amd64=''
    if [ "$pulled" = yes ]; then
        repo_digest="$(docker image inspect "$image" --format '{{index .RepoDigests 0}}' 2>/dev/null || true)"
        raw="$(docker buildx imagetools inspect --raw "$image" 2>/dev/null || true)"
        [ -n "$raw" ] && amd64="$(printf '%s' "$raw" | amd64_from_index)"
    fi

    if   [ "$pulled" != yes ];         then check='NOT PULLED'
    elif [ -z "$expected" ];           then check='no expected digest'
    elif [ -z "$amd64" ];              then check='could not check'
    elif [ "$amd64" = "$expected" ];   then check='MATCH'
    else                                    check='MISMATCH'
    fi

    [ "$pulled" = yes ] || { n_failed=$((n_failed + 1)); failed_ids+=("$id"); }
    [ "$check" = MISMATCH ] && n_mismatch=$((n_mismatch + 1))

    res_rows+=("\"$id\",\"$image\",\"$pulled\",\"$check\",\"$amd64\",\"$expected\",\"$repo_digest\",\"$(date '+%Y-%m-%d %H:%M:%S')\"")
    summary+=("$id|$pulled|$check")
done

# ---- 4. Save and summarise -------------------------------------------------------
header='"id","image","pulled","digest_check","amd64_digest","expected_amd64_digest","repo_digest","pulled_at"'
tmp="$(mktemp)"
{
    echo "$header"
    if [ -n "$only" ] && [ -f "$out" ]; then
        # keep earlier rows for images that were not pulled this time
        tail -n +2 "$out" | tr -d '\r' | while IFS= read -r line; do
            old_id="${line%%,*}"; old_id="${old_id//\"/}"
            keep=1
            for r in "${selected[@]}"; do [ "${r%%,*}" = "$old_id" ] && keep=''; done
            [ -n "$keep" ] && echo "$line"
        done
    fi
    printf '%s\n' "${res_rows[@]}"
} > "$tmp"
mv "$tmp" "$out"

echo
echo "${GREEN}================ Summary ================${RESET}"
printf '%s\n' "id|pulled|digest_check" "--|------|------------" "${summary[@]}" |
    awk -F'|' '{ printf "%-18s %-7s %s\n", $1, $2, $3 }'
echo
echo "Pulled: $((total - n_failed)) of $total.   Digest MISMATCH: $n_mismatch.   Details saved to pulled_digests.csv"
if [ "$n_failed" -gt 0 ]; then
    ids_csv="$(IFS=','; echo "${failed_ids[*]}")"
    echo "${YELLOW}Not pulled: ${ids_csv//,/, }. See the error above each one, fix it (see README, Troubleshooting) and re-run with --only $ids_csv${RESET}"
fi
if [ "$n_mismatch" -gt 0 ]; then
    echo "${YELLOW}A MISMATCH means the registry now serves a different build of that tag than the one listed in images.csv. Note it in the report.${RESET}"
fi
[ "$n_failed" -eq 0 ]
