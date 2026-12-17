#!/bin/bash

set -Eeuo pipefail

# ScootDr PostgreSQL backup configuration
BACKUP_DIR="/Volumes/DATA/Business/scootdr/db_backups"
PG_DUMP="/opt/local/lib/postgresql16/bin/pg_dump"
DB_NAME="scooter_db2"
DB_USER="scooteruser"
DB_HOST="localhost"
DB_PORT="5432"

DATE=$(/bin/date +%F)
FILENAME="scooter_backup_${DATE}.sql.gz"
BACKUP_FILE="$BACKUP_DIR/$FILENAME"
LOGFILE="$BACKUP_DIR/backup.log"
TEMP_FILE=""

# Restrict permissions on newly created files.
umask 077

# Use the protected PostgreSQL password file.
export PGPASSFILE="$HOME/.pgpass"

mkdir -p "$BACKUP_DIR"

# Send all output to the backup log.
exec >> "$LOGFILE" 2>&1

echo
echo "----- $(date '+%Y-%m-%d %H:%M:%S') -----"
echo "Starting backup of $DB_NAME..."

cleanup() {
    if [[ -n "$TEMP_FILE" && -f "$TEMP_FILE" ]]; then
        rm -f "$TEMP_FILE"
    fi
}

trap cleanup EXIT

# Check required files and directories.
if [[ ! -x "$PG_DUMP" ]]; then
    echo "ERROR: pg_dump not found or not executable: $PG_DUMP"
    exit 1
fi

if [[ ! -f "$PGPASSFILE" ]]; then
    echo "ERROR: PostgreSQL password file not found."
    exit 1
fi

if [[ ! -r "$PGPASSFILE" ]]; then
    echo "ERROR: PostgreSQL password file is not readable."
    exit 1
fi

# Never overwrite an existing backup from the same day.
if [[ -e "$BACKUP_FILE" ]]; then
    echo "ERROR: Today's backup already exists: $BACKUP_FILE"
    exit 1
fi

# Create a temporary backup in the destination directory.
TEMP_FILE=$(/usr/bin/mktemp "$BACKUP_DIR/.${FILENAME}.XXXXXX")

# Dump and compress. pipefail ensures pg_dump failures are detected.
if "$PG_DUMP" \
    --no-password \
    -h "$DB_HOST" \
    -p "$DB_PORT" \
    -U "$DB_USER" \
    -d "$DB_NAME" \
    | /usr/bin/gzip -c > "$TEMP_FILE"; then

    echo "Database dump and compression completed."
else
    echo "ERROR: Database dump or compression failed."
    exit 1
fi

# Verify the compressed archive.
if /usr/bin/gzip -t "$TEMP_FILE"; then
    echo "Backup archive integrity verified."
else
    echo "ERROR: Backup archive failed integrity verification."
    exit 1
fi

# Publish the backup only after successful verification.
mv "$TEMP_FILE" "$BACKUP_FILE"
TEMP_FILE=""

echo "BACKUP SUCCESSFUL: $BACKUP_FILE"
echo "Backup size: $(/usr/bin/du -h "$BACKUP_FILE" | /usr/bin/awk '{print $1}')"

# Retain 30 days of backups created by the new backup system.
# Preserve all pre-rollout historical archives.
RETENTION_START_DATE="2026-12-17"
CUTOFF_DATE=$(/bin/date -v-30d +%F)

echo "Applying 30-day retention policy (cutoff: $CUTOFF_DATE)..."

for FILE in "$BACKUP_DIR"/scooter_backup_*.sql.gz; do
    [[ -f "$FILE" ]] || continue

    FILE_DATE="${FILE##*/scooter_backup_}"
    FILE_DATE="${FILE_DATE%.sql.gz}"

    [[ "$FILE_DATE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || continue
    [[ "$FILE_DATE" < "$RETENTION_START_DATE" ]] && continue

    if [[ "$FILE_DATE" < "$CUTOFF_DATE" ]]; then
        echo "Removing expired backup: $FILE"
        rm -- "$FILE"
    fi
done

echo "Backup completed at $(date '+%Y-%m-%d %H:%M:%S')."

