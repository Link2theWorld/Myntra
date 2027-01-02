# Mounts a copy of a folder where only a few kilobytes are free, on Linux:
#   sudo sh full_disk.sh <folder> <mount point> [free kilobytes, 32 by default]
# `umount <mount point>` takes it away again.
set -eu
used=$(du -sk --apparent-size "$1" | cut -f1)
files=$(find "$1" | wc -l)
mkdir -p "$2"
# A file takes whole pages, so the copy may need up to four kilobytes more each.
mount -t tmpfs -o "size=$((used + files * 4 + 64))k" tmpfs "$2"
cp -a "$1/." "$2/"
free=$(df -k --output=avail "$2" | tail -1)
spare=$((free - ${3:-32}))
[ "$spare" -le 0 ] || head -c "${spare}k" /dev/zero > "$2/.ballast"
chown --reference="$1" "$2"
df -k "$2"
