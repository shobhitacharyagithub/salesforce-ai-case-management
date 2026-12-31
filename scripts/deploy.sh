#!/bin/zsh
# Deploys the project with its tests. The hourly "CMS hourly" job blocks Apex deploys
# (Deployment Settings are left unchanged), so it is removed first and scheduled again afterwards.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d)
echo "for (CronTrigger t : [SELECT Id FROM CronTrigger WHERE CronJobDetail.Name = 'CMS hourly']) System.abortJob(t.Id);" > $T/unschedule.apex
echo "if ([SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name = 'CMS hourly'] == 0) System.schedule('CMS hourly', '0 0 * * * ?', new CMS_Scheduler());" > $T/schedule.apex
sf apex run -o refi-dev -f $T/unschedule.apex > /dev/null
sf project deploy start -o refi-dev --source-dir force-app --test-level RunSpecifiedTests --tests CMS_Tests "$@" || STATUS=$?
sf apex run -o refi-dev -f $T/schedule.apex > /dev/null
echo "CMS hourly scheduled again."
exit ${STATUS:-0}
