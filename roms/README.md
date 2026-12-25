# ROM placement

This repository does not include *Super Mario Bros.* Supply your own legally dumped NTSC copy and place it here as `roms/smb1.nes`.

Expected revision: `Super Mario Bros. (W) [!].nes` or `Super Mario Bros. (JU) (PRG0) [!].nes` (40,976 bytes with 16-byte iNES header).

Verify your copy before running:

```bash
python3 scripts/verify_rom.py roms/smb1.nes
```

Expected hashes:

- PRG+CHR body MD5 (without 16-byte iNES header): `8e3630186e35d477231bf8fd50e54cdd` (`base64:jjYwGG411HcjG/j9UOVM3Q==`)
- Standard iNES file SHA-256: `f61548fdf1670cffefcc4f0b7bdcdd9eaba0c226e3b74f8666071496988248de`
