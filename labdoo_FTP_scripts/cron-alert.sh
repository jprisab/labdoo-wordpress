#!/bin/bash
#
# cron-alert.sh - run a cron job, send its output to the journal and email it
# if the job fails (exit code other than 0).
#
# Usage (crontab):  /root/cron-alert.sh <journal-tag> <command> [args...]
#   20 2 * * * /root/cron-alert.sh labdoo_image_snap /root/labdoo-snap-image.sh
#
# Mail settings: /root/.cron-alert.conf (MAIL_FROM, MAIL_TO); SMTP: /root/.msmtprc
# Log of the job: journalctl -t <journal-tag>   Log of the mails: journalctl -t msmtp

[ $# -ge 2 ] || { echo "usage: $0 <journal-tag> <command> [args...]"; exit 2; }
tag=$1; shift
source /root/.cron-alert.conf

out=$(mktemp)
trap 'rm -f "$out"' EXIT

# Run the job; its output goes to the journal as it runs and to $out for the mail
"$@" 2>&1 | tee "$out" | logger -t "$tag"
rc=${PIPESTATUS[0]}

if [ "$rc" -ne 0 ]; then
	{
		echo "From: $MAIL_FROM"
		echo "To: $MAIL_TO"
		echo "Subject: [$(hostname -f)] FAILED: $tag (exit $rc)"
		echo "Content-Type: text/plain; charset=UTF-8"
		echo
		echo "Command: $*"
		echo "Host:    $(hostname -f)   Time: $(date -u '+%F %H:%M UTC')"
		echo "Log:     journalctl -t $tag --since today"
		echo
		echo "--- output ---"
		tail -n 200 "$out"
	} | msmtp -C /root/.msmtprc -t || logger -t "$tag" "cron-alert: could not send the alert mail (see journalctl -t msmtp)"
fi
exit "$rc"
