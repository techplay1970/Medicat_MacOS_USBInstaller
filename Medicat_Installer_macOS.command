#!/bin/bash
# =============================================================================
#  MediCat USB installer for macOS
#  Ported from mon5termatt/medicat_installer (Linux branch).
#
#  What it does (same job as the Windows / Linux installers):
#    1. Installs Ventoy onto a USB stick, natively on macOS (no Windows, no VM)
#       - MBR layout identical to Ventoy2Disk.sh: data partition at sector 2048,
#         32 MB VTOYEFI partition at the end, Ventoy boot code in sectors 0-2047
#    2. Formats the data partition as exFAT, label "Medicat"
#       (macOS can't write NTFS; Ventoy + MediCat boot fine from exFAT,
#        and the stick stays read/write on both Mac and Windows)
#    3. Extracts the MediCat archive onto it
#
#  Usage:  bash Medicat_Installer_macOS.command [path/to/MediCat.USB.v21.12.7z]
#          (or double-click it in Finder)
#  Needs:  macOS 11+, an admin password, Homebrew (for 7-Zip and xz),
#          a USB stick of 32 GB or more (64 GB recommended).
# =============================================================================

set -u
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

# ------------------------------- Settings ------------------------------------
MedicatVersion="v21.12"
Medicat256Hash="a306331453897d2b20644ca9334bb0015b126b8647cecec8d9b2d300a0027ea4"
Medicat7zFile="MediCat.USB.${MedicatVersion}.7z"
MedicatSplitFirst="MediCat.USB.${MedicatVersion}.zip.001"
Medicat7zMinBytes=$((20 * 1024 * 1024 * 1024))
MedicatMirrors=(
	"https://files.medicatusb.com/files/${MedicatVersion}/${Medicat7zFile}"
	"https://files.dog/OD%20Rips/MediCat/${MedicatVersion}/${Medicat7zFile}"
)
UsbMinBytes=$((30 * 1000 * 1000 * 1000))   # "32 GB" sticks report ~30-31 GB
VolumeLabel="Medicat"
VENTOY_SECTOR_NUM=65536                      # 32 MB VTOYEFI partition (Ventoy constant)

ScriptDir="$(cd "$(dirname "$0")" && pwd)"
WorkDir="$(mktemp -d /tmp/medicat_mac.XXXXXX)"
trap 'rm -rf "$WorkDir"' EXIT

# ------------------------------- Output --------------------------------------
if [[ -t 1 ]]; then
	R=$'\033[1;31m'; G=$'\033[1;32m'; Y=$'\033[1;33m'; C=$'\033[1;36m'; W=$'\033[1;37m'; N=$'\033[0m'
else
	R=""; G=""; Y=""; C=""; W=""; N=""
fi
say()  { printf '%s\n' "${C}$*${N}"; }
ok()   { printf '%s\n' "${G}$*${N}"; }
warn() { printf '%s\n' "${Y}$*${N}"; }
die()  { printf '%s\n' "${R}ERROR: $*${N}" >&2; exit 1; }

yesno() {
	local a
	while true; do
		read -r -p "$1 (Y/N) " a </dev/tty || exit 1
		case "$a" in [Yy]|[Yy][Ee][Ss]) return 0;; [Nn]|[Nn][Oo]) return 1;; esac
		warn "Please answer Y or N."
	done
}
pause() { read -r -p "${1:-Press Return to continue...}" _ </dev/tty || exit 1; }

plistval() { # plistval <disk> <key>
	diskutil info -plist "$1" 2>/dev/null | plutil -extract "$2" raw -o - - 2>/dev/null
}
human() { awk -v b="$1" 'BEGIN{ split("B KB MB GB TB",u," "); i=1; while (b>=1000 && i<5){b/=1000;i++}; printf "%.1f %s", b, u[i] }'; }

# ------------------------------- Checks --------------------------------------
[[ "$(uname -s)" == "Darwin" ]] || die "This installer is for macOS only."
[[ $EUID -ne 0 ]] || die "Run this as your normal user (it will ask for your password when needed), not with sudo."
command -v perl >/dev/null || die "perl is missing (it ships with macOS; is this a stripped system?)."

clear 2>/dev/null
printf '%s\n' "${W}=================================================${N}"
printf '%s\n' "${W}      MediCat USB ${MedicatVersion} installer for macOS${N}"
printf '%s\n' "${W}=================================================${N}"
say "This installs Ventoy + MediCat onto a USB stick."
warn "EVERYTHING on the stick you choose will be erased."
echo

# ---------------------------- Dependencies -----------------------------------
SEVENZ=""
for c in 7zz 7z; do command -v "$c" >/dev/null && { SEVENZ="$c"; break; }; done
need=()
[[ -n "$SEVENZ" ]] || need+=(sevenzip)
command -v xz >/dev/null || need+=(xz)
if (( ${#need[@]} )); then
	command -v brew >/dev/null || die "Homebrew is required to install: ${need[*]}
Install it from https://brew.sh, then run this again."
	say "Installing with Homebrew: ${W}${need[*]}"
	brew install "${need[@]}" || die "brew install failed."
	for c in 7zz 7z; do command -v "$c" >/dev/null && { SEVENZ="$c"; break; }; done
	[[ -n "$SEVENZ" ]] || die "7-Zip still not found after install."
fi
ok "Tools OK (7-Zip: $SEVENZ, xz, perl)."

say "Your admin password is needed to write to the USB stick."
sudo -v || die "Admin rights are required."
# keep sudo alive during the long extract
( while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) 2>/dev/null &
SudoKeeper=$!
trap 'kill $SudoKeeper 2>/dev/null; rm -rf "$WorkDir"' EXIT

# ---------------------------- Find MediCat -----------------------------------
Archive=""
if [[ $# -ge 1 && -f "$1" ]]; then
	Archive="$1"
else
	for d in "$ScriptDir" "$PWD" "$HOME/Downloads"; do
		for f in "$d/$Medicat7zFile" "$d/$MedicatSplitFirst"; do
			[[ -f "$f" ]] && { Archive="$f"; break 2; }
		done
	done
fi

if [[ -z "$Archive" ]]; then
	warn "MediCat archive not found (looked for $Medicat7zFile or $MedicatSplitFirst"
	warn "next to this script, in the current folder and in Downloads)."
	echo "  1) Download it now (~21 GB, resumable)"
	echo "  2) Type / drag in the path to the archive"
	echo "  3) Quit"
	read -r -p "Choose 1-3: " choice </dev/tty
	case "$choice" in
		1)
			dest="$HOME/Downloads/$Medicat7zFile"
			freeKB=$(df -k "$HOME/Downloads" | awk 'NR==2{print $4}')
			(( freeKB * 1024 > 22 * 1024 * 1024 * 1024 )) || warn "Less than 22 GB free in Downloads - the download may not fit."
			got=false
			for u in "${MedicatMirrors[@]}"; do
				say "Downloading from: ${W}$u"
				if curl -fL -C - --retry 5 --retry-delay 5 -o "$dest" "$u"; then got=true; break; fi
				warn "That mirror failed, trying the next one..."
			done
			$got || die "All mirrors failed. Download the archive manually (or by torrent) and run again."
			Archive="$dest"
			;;
		2)
			read -r -p "Path: " p </dev/tty
			p="${p%\"}"; p="${p#\"}"; p="${p%\'}"; p="${p#\'}"; p="${p% }"; p="${p//\\ / }"
			[[ -f "$p" ]] || die "File not found: $p"
			Archive="$p"
			;;
		*) exit 0;;
	esac
fi
ok "MediCat archive: $Archive"

# Verify
if [[ "$Archive" == *.7z ]]; then
	size=$(stat -f%z "$Archive")
	(( size >= Medicat7zMinBytes )) || die "$Archive is only $(human "$size") - looks truncated. Delete it and download again."
	if yesno "Verify the SHA256 hash first? (recommended, takes a few minutes)"; then
		say "Hashing..."
		h=$(shasum -a 256 "$Archive" | awk '{print $1}')
		[[ "$h" == "$Medicat256Hash" ]] || die "Hash mismatch - file is corrupt or incomplete.
  got:      $h
  expected: $Medicat256Hash"
		ok "Hash matches."
	fi
else
	say "Testing the split archive set (7-Zip will check all parts)..."
	"$SEVENZ" t "$Archive" >/dev/null || die "Archive test failed - one of the .zip.00x parts is missing or corrupt."
	ok "Archive OK."
fi

# ---------------------------- Pick the USB -----------------------------------
echo
say "External disks connected to this Mac:"
diskutil list external physical
echo
read -r -p "Enter the disk to use (e.g. disk4): " Disk </dev/tty
Disk="${Disk#/dev/}"; Disk="${Disk%%s[0-9]*}"
[[ "$Disk" =~ ^disk[0-9]+$ ]] || die "That isn't a disk identifier."

[[ "$(plistval "$Disk" WholeDisk)" == "true" ]] || die "$Disk is not a whole disk."
[[ "$(plistval "$Disk" Internal)" == "false" ]] || die "$Disk is an INTERNAL disk. Refusing."
[[ "$(plistval "$Disk" VirtualOrPhysical)" != "Virtual" ]] || die "$Disk is a virtual disk. Pick the physical USB disk."
bootDisk=$(plistval / ParentWholeDisk)
[[ "$Disk" != "$bootDisk" ]] || die "$Disk is the disk macOS is running from. Refusing."

TotalBytes=$(plistval "$Disk" TotalSize)
BlockSize=$(plistval "$Disk" DeviceBlockSize)
Media=$(plistval "$Disk" MediaName)
[[ "$BlockSize" == "512" ]] || die "$Disk uses ${BlockSize}-byte sectors; Ventoy needs 512-byte sectors."
(( TotalBytes >= UsbMinBytes )) || die "$Disk is only $(human "$TotalBytes"). MediCat needs a 32 GB or bigger stick."

echo
warn "About to ERASE: /dev/$Disk  -  $Media  -  $(human "$TotalBytes")"
read -r -p "Type the disk name again ($Disk) to confirm: " confirm </dev/tty
[[ "$confirm" == "$Disk" ]] || die "Didn't match. Nothing was changed."

# ---------------------------- Get Ventoy -------------------------------------
say "Looking up the latest Ventoy release..."
VenTag=$(curl -fsSL https://api.github.com/repos/ventoy/Ventoy/releases/latest 2>/dev/null \
	| grep -m1 '"tag_name"' | cut -d'"' -f4)
if [[ -z "$VenTag" ]]; then # API rate-limited: follow the /latest redirect instead
	VenTag=$(curl -fsSIL -o /dev/null -w '%{url_effective}' https://github.com/ventoy/Ventoy/releases/latest | sed 's#.*/tag/##')
fi
VenVer="${VenTag#v}"
[[ "$VenVer" =~ ^[0-9.]+$ ]] || die "Couldn't work out the latest Ventoy version (got '$VenTag')."
say "Downloading Ventoy ${W}$VenVer"
curl -fL --retry 3 -o "$WorkDir/ventoy.tar.gz" \
	"https://github.com/ventoy/Ventoy/releases/download/v${VenVer}/ventoy-${VenVer}-linux.tar.gz" \
	|| die "Ventoy download failed."
tar -xzf "$WorkDir/ventoy.tar.gz" -C "$WorkDir" || die "Couldn't extract Ventoy."
VD="$WorkDir/ventoy-${VenVer}"
for f in boot/boot.img boot/core.img.xz ventoy/ventoy.disk.img.xz; do
	[[ -f "$VD/$f" ]] || die "Ventoy package is missing $f"
done
# Decompress to files first: macOS dd has no iflag=fullblock, so never pipe into it.
xz -dc "$VD/boot/core.img.xz"         > "$WorkDir/core.img"         || die "xz failed (core.img)"
xz -dc "$VD/ventoy/ventoy.disk.img.xz" > "$WorkDir/ventoy.disk.img" || die "xz failed (ventoy.disk.img)"
coreSize=$(stat -f%z "$WorkDir/core.img")
(( coreSize <= 2047 * 512 )) || die "core.img is bigger than the 2047-sector gap."
efiSize=$(stat -f%z "$WorkDir/ventoy.disk.img")
(( efiSize == VENTOY_SECTOR_NUM * 512 )) || die "ventoy.disk.img is $efiSize bytes, expected $((VENTOY_SECTOR_NUM*512))."
ok "Ventoy $VenVer ready."

# ---------------------------- Layout (same math as Ventoy2Disk.sh, MBR) ------
Sectors=$(( TotalBytes / 512 ))
P1Start=2048
P1End=$(( Sectors - VENTOY_SECTOR_NUM - 1 ))
P2Start=$(( P1End + 1 ))
mod=$(( P2Start % 8 ))
if (( mod > 0 )); then P1End=$(( P1End - mod )); P2Start=$(( P1End + 1 )); fi
P1Size=$(( P1End - P1Start + 1 ))
(( P1End + 1 + VENTOY_SECTOR_NUM <= Sectors )) || die "Layout math error."
(( Sectors <= 4294967295 )) || die "Disk is over 2 TiB; MBR layout can't address it."

DiskUUID=$(uuidgen | tr -d '-')
DiskSig=$(uuidgen | tr -d '-' | cut -c1-8)

# Build sector 0: Ventoy boot.img code + disk UUID/signature + partition table + 55AA
perl -e '
	my ($img,$uuid,$sig,$s1,$n1,$s2,$n2,$out)=@ARGV;
	open(my $b,"<",$img) or die; binmode $b; read($b,my $code,446)==446 or die "short boot.img"; close $b;
	substr($code,384,16)=pack("H32",$uuid);
	substr($code,440,4)=pack("H8",$sig);
	substr($code,444,2)="\0\0";
	my $e=sub{ my($act,$type,$s,$n)=@_; pack("C C3 C C3 V V",$act,0xFE,0xFF,0xFF,$type,0xFE,0xFF,0xFF,$s,$n) };
	my $mbr=$code.$e->(0x80,0x07,$s1,$n1).$e->(0x00,0xEF,$s2,$n2).("\0" x 32)."\x55\xAA";
	length($mbr)==512 or die "bad mbr length";
	open(my $o,">",$out) or die; binmode $o; print $o $mbr; close $o;
' "$VD/boot/boot.img" "$DiskUUID" "$DiskSig" "$P1Start" "$P1Size" "$P2Start" "$VENTOY_SECTOR_NUM" "$WorkDir/mbr.bin" \
	|| die "Couldn't build the MBR."

RDISK="/dev/r$Disk"

# ---------------------------- Write ------------------------------------------
say "Unmounting $Disk..."
diskutil unmountDisk force "$Disk" >/dev/null || die "Couldn't unmount $Disk (close anything using it)."

say "Writing the partition table..."
sudo dd if=/dev/zero of="$RDISK" bs=512 count=2048 2>/dev/null || die "Write failed - is the stick write-protected?"
sudo dd if=/dev/zero of="$RDISK" bs=4096 count=4 seek=$(( P2Start / 8 )) 2>/dev/null
sudo dd if="$WorkDir/mbr.bin" of="$RDISK" bs=512 count=1 conv=notrunc 2>/dev/null || die "MBR write failed."
sync

# macOS re-reads the table when the raw device closes; wait for the slice to show up.
say "Waiting for macOS to see the new partitions..."
found=false
for i in $(seq 1 20); do
	diskutil unmountDisk force "$Disk" >/dev/null 2>&1
	if diskutil info "${Disk}s1" >/dev/null 2>&1; then found=true; break; fi
	sleep 1
done
if ! $found; then
	warn "macOS hasn't picked up the new partitions yet."
	pause "Unplug the stick, plug it back in, wait 5 seconds, then press Return..."
	echo; diskutil list external physical
	read -r -p "Enter the stick's disk name again (it may have changed): " Disk2 </dev/tty
	Disk2="${Disk2#/dev/}"
	# Make sure it's the same stick: check our freshly written disk signature
	sigNow=$(sudo dd if="/dev/r$Disk2" bs=512 count=1 2>/dev/null | dd bs=1 skip=440 count=4 2>/dev/null | xxd -p)
	[[ "$sigNow" == "$DiskSig" ]] || die "/dev/$Disk2 is not the stick we just partitioned. Stopping."
	Disk="$Disk2"; RDISK="/dev/r$Disk"
	diskutil info "${Disk}s1" >/dev/null 2>&1 || die "Partition 1 still not visible."
fi

say "Formatting the data partition as exFAT ($VolumeLabel)..."
diskutil unmountDisk force "$Disk" >/dev/null 2>&1
if ! sudo newfs_exfat -v "$VolumeLabel" "/dev/r${Disk}s1" >/dev/null 2>&1; then
	diskutil eraseVolume ExFAT "$VolumeLabel" "${Disk}s1" >/dev/null || die "exFAT format failed."
fi

say "Writing Ventoy boot code and EFI partition..."
cat "$WorkDir/mbr.bin" "$WorkDir/core.img" > "$WorkDir/head.img"
truncate -s 1048576 "$WorkDir/head.img"
sleep 3   # let macOS finish auto-mounting the new exFAT partition
written=false
for i in 1 2 3 4 5; do
	diskutil unmountDisk force "$Disk" >/dev/null 2>&1
	if sudo perl -e '
		use Fcntl; my ($dev,$efi,$off,$head)=@ARGV;
		sysopen(my $d,$dev,O_RDWR) or die "open $dev: $!\n";
		sub put { my ($f,$o)=@_; open(my $s,"<",$f) or die "$f: $!\n"; binmode $s;
			defined sysseek($d,$o,0) or die "seek: $!\n";
			while (my $n=sysread($s,my $b,1<<20)) { (syswrite($d,$b)//-1)==$n or die "write at $o: $!\n"; }
			close $s }
		put($efi,$off); put($head,0); close $d or die "close: $!\n";
	' "$RDISK" "$WorkDir/ventoy.disk.img" $(( P2Start * 512 )) "$WorkDir/head.img"; then
		written=true; break
	fi
	warn "Stick busy, retrying ($i/5)..."; sleep 2
done
$written || die "Couldn't write Ventoy boot code (error above)."
sync

# Verify what's on the stick
sudo dd if="$RDISK" bs=512 count=1 2>/dev/null > "$WorkDir/check0.bin"
cmp -s "$WorkDir/check0.bin" "$WorkDir/mbr.bin" || die "Sector 0 verify failed."
sudo dd if="$RDISK" bs=4096 skip=$(( P2Start / 8 )) count=$(( VENTOY_SECTOR_NUM / 8 )) 2>/dev/null > "$WorkDir/checkefi.bin"
cmp -s "$WorkDir/checkefi.bin" "$WorkDir/ventoy.disk.img" || die "VTOYEFI verify failed."
ok "Ventoy $VenVer installed and verified."

# ---------------------------- Mount + extract --------------------------------
diskutil mount "${Disk}s1" >/dev/null || die "Couldn't mount the $VolumeLabel partition."
Mnt=$(plistval "${Disk}s1" MountPoint)
[[ -n "$Mnt" && -d "$Mnt" ]] || die "Mount point not found."
ok "Mounted at $Mnt"

# Keep Spotlight from crawling 20 GB of tools while we write
sudo mdutil -i off "$Mnt" >/dev/null 2>&1
touch "$Mnt/.metadata_never_index" 2>/dev/null

freeKB=$(df -k "$Mnt" | awk 'NR==2{print $4}')
(( freeKB * 1024 >= 26 * 1024 * 1024 * 1024 )) || warn "Only $(human $((freeKB*1024))) free on the stick - extraction may run out of space."

say "Extracting MediCat to the stick. This takes a while (30-90 min depending on the stick)..."
"$SEVENZ" x -y -bsp1 -o"$Mnt" "$Archive" || die "Extraction failed."

say "Cleaning up macOS metadata files..."
find "$Mnt" -name '._*' -type f -delete 2>/dev/null
rm -rf "$Mnt/.Spotlight-V100" "$Mnt/.fseventsd" "$Mnt/.Trashes" 2>/dev/null
sync

[[ -d "$Mnt/ventoy" ]] || warn "No 'ventoy' folder found at the top of the stick - check the archive extracted to the root."

say "Ejecting..."
diskutil eject "$Disk" >/dev/null || warn "Eject failed - eject it from Finder before unplugging."

echo
ok "Done! MediCat $MedicatVersion with Ventoy $VenVer is ready on the stick."
say "Boot a PC from it (F12 / F11 / Esc boot menu). Secure Boot: enroll the Ventoy key on first boot, or turn Secure Boot off."
