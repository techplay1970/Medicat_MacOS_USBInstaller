# Medicat macOS USB Installer

Build a bootable [MediCat USB](https://medicatusb.com) stick **from a Mac**, natively. You don't need Windows, a VM, or Boot Camp.

It does the same job as the official Windows and Linux installers:

1. Installs [Ventoy](https://www.ventoy.net) onto the USB stick using the same MBR layout as `Ventoy2Disk.sh`
2. Formats the data partition as **exFAT** with the label `Medicat`
3. Extracts the MediCat archive onto the stick

> **Why exFAT and not NTFS?** macOS can't write NTFS. Ventoy and MediCat boot fine from exFAT, and the stick stays read/write on both Mac and Windows.

---

## ⚠️ Disclaimer

- **This erases the whole USB stick you pick.** Double-check the disk identifier before you confirm.
- This is an **unofficial** hobby project. It is **not affiliated with or endorsed by** the MediCat USB team or the Ventoy project.
- It's provided **as is, with no warranty**. Use it at your own risk. The author isn't responsible for data loss, damaged drives, or anything else that goes wrong.
- This script **does not include or redistribute** MediCat or Ventoy. It downloads them from their official sources or uses files you already have.
- MediCat bundles third-party tools. You're responsible for following their licenses and the laws where you live.

---

## Requirements

- macOS 11 (Big Sur) or newer, on Apple Silicon or Intel
- An admin password (needed to write to the USB stick)
- [Homebrew](https://brew.sh) (the script uses it to install `sevenzip` and `xz` if they're missing)
- A USB stick of **32 GB or more** (64 GB recommended)
- About 22 GB of free space if you let the script download MediCat

---

## Usage

```bash
git clone https://github.com/techplay1970/Medicat_MacOS_USBInstaller.git
cd Medicat_MacOS_USBInstaller
bash Medicat_Installer_macOS.command
```

To **double-click** it in Finder instead, make it executable once first:

```bash
chmod +x Medicat_Installer_macOS.command
```

After that, double-click `Medicat_Installer_macOS.command`. If macOS blocks it, right-click it and choose **Open**.

If you already have the archive, pass its path:

```bash
bash Medicat_Installer_macOS.command ~/Downloads/MediCat.USB.v21.12.7z
```

Run it as your normal user, **not** with `sudo`. It asks for your password when it needs it.

### What happens

1. Checks for its tools and installs any missing ones with Homebrew
2. Looks for `MediCat.USB.v21.12.7z` (or the split `.zip.001` set) next to the script, in the current folder, and in `~/Downloads`. If it can't find the archive, it offers to download it (resumable) or lets you drag in a path
3. Checks the archive. A `.7z` gets an optional SHA-256 check, and a split set gets a 7-Zip test
4. Lists external disks and asks which one to use, then asks you to **type the name again** to confirm
5. Downloads the latest Ventoy release, writes the boot code, the partition table, and the VTOYEFI partition, then verifies them
6. Formats the data partition as exFAT and extracts MediCat onto it (30 to 90 minutes, depending on the stick)
7. Cleans up macOS metadata files (`._*`, `.Spotlight-V100`, and so on) and ejects the stick

### Safety checks

The script refuses to touch a disk if:
- it's an **internal** disk
- it's the disk macOS is booted from
- it's a virtual disk, or a partition instead of a whole disk
- it uses anything other than 512-byte sectors
- it's smaller than 32 GB or larger than 2 TiB (the MBR limit)

---

## Booting

Boot the PC from the stick using its boot menu key (usually **F12**, **F11**, or **Esc**).

**Secure Boot:** the first time you boot, enroll the Ventoy key, or turn Secure Boot off in the firmware settings.

---

## Troubleshooting

| Problem | Fix |
|---|---|
| "Couldn't unmount" | Close Finder windows or apps using the stick and run the script again |
| New partitions don't show up | The script asks you to unplug the stick and plug it back in, and it checks that it's the same stick before going on |
| Hash mismatch / archive too small | The download is incomplete or corrupt. Delete it and download it again |
| "Write failed" | The stick may be write-protected or failing. Try another stick |

---

## Credits

- **[MediCat USB](https://medicatusb.com)**: the MediCat team, for the toolkit itself
- **[mon5termatt/medicat_installer](https://github.com/mon5termatt/medicat_installer)**: the original installer. This script is a macOS port of its Linux branch
- **[Ventoy](https://github.com/ventoy/Ventoy)**: longpanda and contributors, for the bootloader
