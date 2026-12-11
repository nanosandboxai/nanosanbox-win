el() { awk -v a="$1" -v b="$(cut -d' ' -f1 /proc/uptime)" 'BEGIN{printf "%.2f s", b-a}'; }
mount -t virtiofs work /mnt || echo MOUNT_FAILED
cd /mnt
echo hello > new.txt && echo appended >> new.txt && echo "RW: $(tr '\n' '|' < new.txt)"
printf '#!/bin/sh\necho EXEC_OK\n' > run.sh; chmod +x run.sh; echo "CHMOD: mode=$(stat -c %a run.sh) $(./run.sh)"
ln -s new.txt link.txt; echo "SYMLINK: $(stat -c %F link.txt) -> $(readlink link.txt): $(head -1 link.txt)"
echo lower > case.txt; echo upper > CASE.txt; echo "CASE: entries=$(ls | grep -ic '^case.txt$') case.txt=$(cat case.txt) CASE.txt=$(cat CASE.txt)"
echo "OWNER: $(stat -c '%u:%g %a' new.txt)"
apk add -q git >/dev/null 2>&1; echo "APK_GIT_EXIT=$?"
git config --global --add safe.directory '*'
cd /mnt/repo && echo "REPO_FILES=$(find . -type f -not -path './.git/*' | wc -l)"
t=$(cut -d' ' -f1 /proc/uptime); n=$(git status --porcelain | wc -l); echo "GIT_STATUS_1: $(el $t) dirty=$n"
t=$(cut -d' ' -f1 /proc/uptime); n=$(git status --porcelain | wc -l); echo "GIT_STATUS_2: $(el $t) dirty=$n"
echo SPIKE_OK
