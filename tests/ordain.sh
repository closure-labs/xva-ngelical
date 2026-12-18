#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -rf -- "$d"' EXIT
cp anoint smite temple.pkr.hcl "$d"
mkdir "$d/tools" "$d/bin" "$d/.git"
cp tools/ordain.sh "$d/tools/"
cd "$d"
export PATH="$d/bin:$PATH"
unset GITHUB_ACTIONS
cat > bin/packer <<'MOCK'
#!/bin/bash
set -eu
echo "$*" >>calls
[[ $3 == "excommunicate=true" || $3 == "excommunicate=false" ]]
[[ $4 == temple.pkr.hcl ]]
if [[ $1 == build ]]; then
    mkdir -p xva-ngelical-build/dist
    cd xva-ngelical-build/dist
    echo check > artifact
    sha256sum artifact > SHA256SUMS
fi
MOCK
printf '#!/bin/bash\necho " M fixture"\n' > bin/git
chmod +x bin/packer bin/git
if ./anoint --build 2>/dev/null; then exit 1; fi
if GITHUB_ACTIONS=true ./anoint --build --heresy 2>/dev/null; then exit 1; fi
if ./anoint --build --xva latest 2>/dev/null; then exit 1; fi
if ./smite --cache / 2>/dev/null; then exit 1; fi
[[ ! -e calls ]]
./anoint --build --heresy --excommunicate
grep -Fxq 'build -var excommunicate=true temple.pkr.hcl' calls
if ./anoint --build --heresy 2>/dev/null; then exit 1; fi
[[ $(wc -l <calls) == 2 ]]
echo 'Local build CLI tests passed'
