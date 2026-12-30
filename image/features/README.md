# Image features

The PS5 files of the image, one folder per feature. `build_files/build.sh` copies each `files/` over the image's
`/` and enables the units listed in `units`. One image serves every console, and it knows which one it runs on from the
kernel's `/sys/firmware/ps5` (the GPU's PCI ID on older kernels), through `/usr/libexec/ps5/model.sh`:

- **A unit for some models only** says so in its `[Install]` section: `WantedBy=ps5-pro.target`, `ps5-original.target`,
  `ps5-revised.target` or `ps5-oberon.target` (original and revised). At boot `ps5-model-generator` makes
  `ps5-console.target` pull in the targets of this console only, so the unit never starts on the others
  (`systemctl list-dependencies ps5-console.target` shows them). A unit for every console keeps its usual target.
- **A script that behaves differently per model** asks `ps5_has <name>`, and the difference is written once, in
  `base/files/usr/libexec/ps5/models/<model>.conf` (`original`, `revised`, `pro`, `unknown`). `ps5_is_oberon` and
  `ps5_is_pro` stay for what is about the model itself, such as a one-time fix for the Pro.
- **A chip that differs** (IW620 or MediaTek wireless, a Bluetooth chip) is matched on its own ID, in udev rules or the
  script: that is a part, not a console model.

| Feature | What it does | Models |
|---|---|---|
| `base` | the model library, the model targets and their generator, the per-model differences (`models/`), rescue and emergency shells, firmware staging order, sshd and extra gettys | all |
| `boot` | the boot partition (`/boot/efi`, `/dev/ps5-boot`), kernel arguments and their restore, the initramfs modules (loader dumps, ostree path, rollback), boot success marker, no "Take Ownership" of the system drive | all |
| `updates` | bootc sync to the boot partition, Steam's OS update channel, the image signing key | all |
| `install` | first boot settings, root partition growth, swap file, SELinux relabel | all (Pro: old GPU limit removed once) |
| `reboot` | warm reboot into Linux with kexec, reboot to the PS5 system | all |
| `power` | `ps5-perf` and the Oberon power settings, `ps5-fan`, clock-gating check, USB runtime power policy | Oberon (original, revised); Pro boost only on the Pro; fan all |
| `graphics` | DirectMesh, the mesh-shader RADV, as the session's Vulkan driver | Oberon |
| `session` | Game Mode session hooks (a first picture while Steam starts), autologin clock fix | all |
| `bluetooth` | IW620, MediaTek and Pro Bluetooth: controller import, connectable mode, revive, a controller that is dead after a wake, the Pro's own address | all (Pro address only on the Pro) |
| `wifi` | IW620 Wi-Fi driver options, NetworkManager settings, Ethernet and Wi-Fi on one network, repair service, Bazzite's Wi-Fi migration only once | all |

A new feature is a new folder with `files/` and, if it has units to enable, a `units` file: `build.sh` needs no change.
