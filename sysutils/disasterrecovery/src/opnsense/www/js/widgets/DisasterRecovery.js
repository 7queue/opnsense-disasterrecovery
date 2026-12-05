export default class DisasterRecovery extends BaseTableWidget {
    constructor(config) {
        super(config);
        this.tickTimeout = 60;
    }

    getGridOptions() {
        return {
            sizeToContent: 650
        };
    }

    getMarkup() {
        let $container = $('<div></div>');
        let $table = this.createTable('disasterrecovery-table', {
            headerPosition: 'left'
        });
        $container.append($table);
        return $container;
    }

    async onWidgetTick() {
        const data = await this.ajaxCall('/api/disasterrecovery/service/status', {}, 'POST');
        if (!data || !data.result) {
            this.updateTable('disasterrecovery-table', [
                ['Status', '<span class="label label-danger">Probe Error</span>']
            ]);
            return;
        }

        const res = data.result;
        const modeBadge = res.failover_active
            ? '<span class="label label-warning"><i class="fa fa-exclamation-triangle fa-fw"></i> FAILOVER MODE (' + res.boot_pool + ')</span>'
            : '<span class="label label-success"><i class="fa fa-check-circle fa-fw"></i> Normal (' + res.boot_pool + ')</span>';

        const healthBadge = (res.boot_health === 'ONLINE')
            ? '<span class="label label-success">' + res.boot_health + '</span>'
            : '<span class="label label-danger">' + res.boot_health + '</span>';

        const targetBadge = res.backup_pool_detected
            ? '<span class="label label-info">' + res.backup_pool_state + '</span>'
            : '<span class="label label-default">Disconnected / Not Present</span>';

        let lastRunText = 'Never';
        if (res.last_run && res.last_run.last_run !== 'Never') {
            let runBadge = '<span class="label label-danger">ERROR</span>';
            if (res.last_run.status === 'ok') {
                runBadge = '<span class="label label-success">OK</span>';
            } else if (res.last_run.status === 'running') {
                runBadge = '<span class="label label-info"><i class="fa fa-spinner fa-spin fa-fw"></i> RUNNING</span>';
            }
            lastRunText = `${runBadge} ${res.last_run.last_run} (${res.last_run.mode})`;
        }

        const rows = [
            ['Boot Mode', modeBadge],
            ['Active Pool Health', healthBadge],
            ['Target Drive', targetBadge],
            ['Last Clone Run', lastRunText],
            ['Control Panel', '<a href="/ui/disasterrecovery"><i class="fa fa-life-ring fa-fw"></i> Open Disaster Recovery</a>']
        ];

        this.updateTable('disasterrecovery-table', rows);
    }
}
