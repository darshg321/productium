import argparse
from pathlib import Path

from .app import Settings
from .backups import BackupStore


def main() -> None:
    parser = argparse.ArgumentParser(description="Stage a sealed Productium backup for review on the owner's phone.")
    parser.add_argument("owner", help="SHA-256 hex digest of the device key")
    parser.add_argument("backup", type=Path, help="PBK1 backup encrypted for that device")
    args = parser.parse_args()
    settings = Settings()
    with args.backup.open("rb") as file:
        data = file.read(settings.max_backup_bytes + 1)
    if not 32 < len(data) <= settings.max_backup_bytes or not data.startswith(b"PBK1"):
        parser.error("expected a sealed PBK1 backup within the configured size limit")
    store = BackupStore(settings.data_dir / "backups", keep=settings.backups_kept)
    try:
        store.stage_proposal(args.owner, data)
    except ValueError as error:
        parser.error(str(error))
    print("Backup staged; the device must accept it before restoring.")


if __name__ == "__main__":
    main()
