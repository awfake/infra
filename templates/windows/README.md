# Windows Server template

Made by hand, once:

1. Install Windows Server 2022 or 2025 in a VM with the settings from `template.json`
   (UEFI/`ovmf` BIOS with an EFI disk, `q35` machine, system disk on `scsi0`, VirtIO SCSI and network).
2. Install the VirtIO drivers and the QEMU guest agent (both on the virtio-win ISO).
   Without the agent, OpenTofu waits 15 minutes for the VM and then fails.
3. Install Cloudbase-Init. Turn on `ExtendVolumesPlugin`, so C: grows when `disk` grows.
4. Run sysprep (Cloudbase-Init's installer can do it), shut down, and convert the VM to a
   template with the ID from `template.json`.
