"""Verify that a user-supplied Super Mario Bros. ROM matches the revision
required by the World 1-2 VRAM overflow TAS (NTSC World / Japan-USA PRG0).
"""
import base64
import hashlib
import sys
from pathlib import Path

EXPECTED_BODY_MD5 = "8e3630186e35d477231bf8fd50e54cdd"
EXPECTED_BODY_B64 = "jjYwGG411HcjG/j9UOVM3Q=="
EXPECTED_BODY_SIZE = 40960  # 32 KB PRG-ROM + 8 KB CHR-ROM


def main():
    repo_root = Path(__file__).resolve().parent.parent
    rom_path = Path(sys.argv[1]) if len(sys.argv) > 1 else (repo_root / "roms" / "smb1.nes")
    if not rom_path.is_file():
        print(f"ROM not found: {rom_path}")
        print("Place your legally dumped Super Mario Bros. (W) [!] / (JU) (PRG0) [!] ROM at roms/smb1.nes.")
        sys.exit(1)

    data = rom_path.read_bytes()
    has_ines = data[:4] == b"NES\x1a"
    body = data[16:] if has_ines else data
    md5_hex = hashlib.md5(body).hexdigest()
    md5_b64 = base64.b64encode(hashlib.md5(body).digest()).decode("ascii")
    sha256 = hashlib.sha256(data).hexdigest()

    print(f"File:        {rom_path}")
    print(f"Size:        {len(data)} bytes (iNES header: {'yes' if has_ines else 'no'})")
    print(f"Body MD5:    {md5_hex} (base64:{md5_b64})")
    print(f"File SHA256: {sha256}")

    if len(body) != EXPECTED_BODY_SIZE or md5_hex != EXPECTED_BODY_MD5:
        print("\nMISMATCH: expected PRG+CHR body MD5", EXPECTED_BODY_MD5, f"(base64:{EXPECTED_BODY_B64}).")
        print("The World 1-2 ACE TAS requires the NTSC Super Mario Bros. (W) [!] / (JU) (PRG0) [!] revision.")
        sys.exit(2)

    print("\nOK: ROM matches the verified Super Mario Bros. (JU) (PRG0) revision.")


if __name__ == "__main__":
    main()
