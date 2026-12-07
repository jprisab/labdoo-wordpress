#!/bin/bash
#
# labdoo-snap-image.sh - AMI backups of the Labdoo EC2 machines
#
# Runs on the support machine ftp.labdoo.org, from root's crontab, once a day:
#   20 2 * * * /root/cron-alert.sh labdoo_image_snap /root/labdoo-snap-image.sh
# (cron-alert.sh sends the output to the journal and emails it if the run fails)
#
# For every machine in the BACKUP SCHEDULE below, each run:
#   1. Creates a new AMI (without rebooting the machine) if the newest one is
#      at least EVERY_DAYS old.
#   2. Copies it to the backup account, in another region (if COPY is yes).
#   3. Keeps the KEEP newest backups in each account and deletes the older ones
#      (AMI + snapshots).
#
# Only AMIs named exactly <PREFIX>-YYYYMMDD (and Backup-<PREFIX>-YYYYMMDD in the
# backup account) are ever touched: AMIs made by hand with other names are safe.
#
# Usage:
#   labdoo-snap-image.sh             normal run (what cron does)
#   labdoo-snap-image.sh --dry-run   show what would be done, change nothing
#
# Account and instance IDs live in .aws_profiles next to this script (not in
# git, see .aws_profiles.example). Log: journalctl -t labdoo_image_snap

# ============================================================================
# BACKUP SCHEDULE - edit here
#
SCHEDULE=(
# NAME       INSTANCE (in .aws_profiles)  EVERY_DAYS  KEEP  COPY  AMI NAME PREFIX
  "Drupal     instance_drupal              2           3     yes   LabdooProductionAMI"
  "WordPress  instance_wordpress           14          2     yes   LabdooWordPressAMI"
)
#
# EVERY_DAYS  how often a new AMI is made (1 = every day, 14 = every two weeks)
# KEEP        how many AMIs are kept in each account, the newest ones
# COPY        yes = also copy every new AMI to the backup account
# ============================================================================

set -uo pipefail

AWS=${AWS_CLI:-/usr/bin/aws}
TODAY=$(date -u +%Y%m%d)
DRY_RUN=no
[ "${1:-}" = "--dry-run" ] && DRY_RUN=yes
JOB=""
new_image=""

log() { echo "[$JOB] $*"; }
die() { echo "ERROR: $*"; exit 1; }


# --- Configuration ----------------------------------------------------------

config_file="${AWS_PROFILES_FILE:-$(dirname "$(readlink -f "$0")")/.aws_profiles}"
[ -r "$config_file" ] || die "config file $config_file not found (see .aws_profiles.example)"
# shellcheck source=.aws_profiles.example
source "$config_file"
for var in profile_src region_src profile_dst region_dst userid_dst; do
	[ -n "${!var:-}" ] || die "$var is not set in $config_file"
done


# --- AWS helpers ------------------------------------------------------------
# "src" is the account where the machines run, "dst" the backup account.

aws_in() {
	local account=$1; shift
	if [ "$account" = src ]; then
		"$AWS" --profile "$profile_src" --region "$region_src" --output text "$@"
	else
		"$AWS" --profile "$profile_dst" --region "$region_dst" --output text "$@"
	fi
}

# Backups named <prefix>-YYYYMMDD in an account, newest first: "created image_id name"
list_backups() {
	local account=$1 prefix=$2 name image created
	aws_in "$account" ec2 describe-images --owners self \
		--filters "Name=name,Values=${prefix}-*" \
		--query 'Images[].[Name,ImageId,CreationDate]' |
	while read -r name image created; do
		if [[ $name =~ ^${prefix}-[0-9]{8}$ ]]; then echo "$created $image $name"; fi
	done | sort -r
}

snapshots_of() {
	aws_in "$1" ec2 describe-images --image-ids "$2" \
		--query 'Images[0].BlockDeviceMappings[].Ebs.SnapshotId' | tr '\t' '\n' | grep '^snap-'
}

# Wait until an AMI is ready (up to 90 minutes)
wait_for_ami() {
	local account=$1 image=$2 state i
	for (( i = 0; i < 180; i++ )); do
		state=$(aws_in "$account" ec2 describe-images --image-ids "$image" --query 'Images[0].State' 2>/dev/null)
		case "$state" in
			available) return 0 ;;
			failed|invalid|error|deregistered) log "AMI $image is $state"; return 1 ;;
		esac
		sleep 30
	done
	log "timed out waiting for AMI $image"
	return 1
}

# Let the backup account use (Add) or stop using (Remove) an AMI and its snapshots
set_sharing() {
	local action=$1 image=$2 snap; shift 2
	aws_in src ec2 modify-image-attribute --image-id "$image" \
		--launch-permission "{\"$action\":[{\"UserId\":\"$userid_dst\"}]}" || return 1
	for snap in "$@"; do
		aws_in src ec2 modify-snapshot-attribute --snapshot-id "$snap" \
			--attribute createVolumePermission --operation-type "${action,,}" \
			--user-ids "$userid_dst" || return 1
	done
}


# --- Steps ------------------------------------------------------------------

# Sets new_image to the ID of the new AMI
create_ami() {
	local instance=$1 name=$2
	log "creating $name from $instance"
	new_image=$(aws_in src ec2 create-image --no-reboot --instance-id "$instance" \
		--name "$name" --description "Labdoo $JOB backup, $TODAY" --query ImageId) || return 1
	wait_for_ami src "$new_image" || return 1
	log "created $new_image"
}

copy_to_backup_account() {
	local image=$1 name=$2 snaps copy rc=0
	snaps=$(snapshots_of src "$image")
	log "copying $name to $profile_dst ($region_dst) as Backup-$name"
	# shellcheck disable=SC2086  # one argument per snapshot
	set_sharing Add "$image" $snaps || rc=1
	if [ $rc = 0 ]; then
		copy=$(aws_in dst ec2 copy-image --source-region "$region_src" --source-image-id "$image" \
			--name "Backup-$name" --description "Labdoo $JOB backup, $TODAY" --query ImageId) &&
			wait_for_ami dst "$copy" || rc=1
	fi
	# shellcheck disable=SC2086
	set_sharing Remove "$image" $snaps || log "could not stop sharing $image with $profile_dst"
	[ $rc = 0 ] && log "copied as $copy"
	return $rc
}

delete_ami() {
	local account=$1 image=$2 snaps snap
	snaps=$(snapshots_of "$account" "$image")
	aws_in "$account" ec2 deregister-image --image-id "$image" || return 1
	for snap in $snaps; do
		aws_in "$account" ec2 delete-snapshot --snapshot-id "$snap" || log "could not delete $snap"
	done
}

# Keep the <keep> newest backups named <prefix>-YYYYMMDD, delete the rest
delete_old_backups() {
	local account=$1 prefix=$2 keep=$3 list n=0 created image name
	list=$(list_backups "$account" "$prefix") || { log "cannot list $prefix AMIs"; return 1; }
	while read -r created image name <&3; do
		[ -n "$image" ] || continue
		n=$((n + 1))
		if (( n <= keep )); then
			log "keeping  $name ($image)"
		elif [ "$DRY_RUN" = yes ]; then
			log "would delete $name ($image) and its snapshots"
		else
			log "deleting $name ($image) and its snapshots"
			delete_ami "$account" "$image" || log "could not delete $image"
		fi
	done 3<<< "$list"
}

# One machine of the schedule
backup_machine() {
	local instance=${!1:-} every=$2 keep=$3 copy=$4 prefix=$5
	local name="$prefix-$TODAY" list newest age due=yes keep_now=$keep src_ok=yes dst_ok=yes

	[ -n "$instance" ] || { log "ERROR: $1 is not set in $config_file"; return 1; }
	[[ $every =~ ^[1-9][0-9]*$ && $keep =~ ^[1-9][0-9]*$ ]] || { log "ERROR: EVERY_DAYS and KEEP must be numbers >= 1"; return 1; }
	log "instance $instance: every $every day(s), keep $keep, copy to backup account: $copy"

	# 1. Is a new backup due?
	list=$(list_backups src "$prefix") || { log "ERROR: cannot list AMIs"; return 1; }
	newest=$(head -1 <<< "$list" | awk '{print $3}')
	if [ -n "$newest" ]; then
		age=$(( ( $(date -u -d "$TODAY" +%s) - $(date -u -d "${newest##*-}" +%s) ) / 86400 ))
		log "newest backup: $newest ($age day(s) old)"
		(( age >= every )) || due=no
	fi

	# 2. New AMI and copy to the backup account
	if [ $due = no ]; then
		log "no backup due, next one in $((every - age)) day(s)"
	elif [ "$DRY_RUN" = yes ]; then
		log "would create $name"
		[ "$copy" = yes ] && log "would copy it to $profile_dst as Backup-$name"
		keep_now=$((keep - 1))            # the new AMI will be one of the kept ones
	elif create_ami "$instance" "$name"; then
		if [ "$copy" = yes ] && ! copy_to_backup_account "$new_image" "$name"; then
			log "ERROR: copy failed, old backups in $profile_dst are not deleted"
			dst_ok=no
		fi
	else
		log "ERROR: AMI creation failed, old backups are not deleted"
		src_ok=no; dst_ok=no
	fi

	# 3. Retention
	[ $src_ok = yes ] && delete_old_backups src "$prefix" "$keep_now"
	[ "$copy" = yes ] && [ $dst_ok = yes ] && delete_old_backups dst "Backup-$prefix" "$keep_now"

	[ $src_ok = yes ] && [ $dst_ok = yes ]
}


# --- Main -------------------------------------------------------------------

echo "labdoo-snap-image.sh $TODAY: $profile_src ($region_src) -> backup account $profile_dst ($region_dst)"
[ "$DRY_RUN" = yes ] && echo "DRY RUN: nothing will be created or deleted"

failed=0
for job in "${SCHEDULE[@]}"; do
	read -r JOB instance_var every keep copy prefix <<< "$job"
	backup_machine "$instance_var" "$every" "$keep" "$copy" "$prefix" || failed=1
done

JOB=""
echo "Completed execution of labdoo-snap-image.sh"
exit $failed
