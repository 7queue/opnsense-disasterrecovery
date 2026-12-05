<div id="failover-alert" class="alert alert-warning" style="display: none;">
    <strong><i class="fa fa-exclamation-triangle fa-fw"></i> Failover Mode Active:</strong>
    This system is currently booted from <code>zroot_backup</code>. To restore normal <code>zroot</code> operation onto a replacement or internal drive, select the target disk below, initialize it as <code>zroot</code>, and click <strong>Clone zroot_backup to zroot Now</strong>.
</div>
<div class="content-box" style="margin-bottom: 20px;">
    <div class="content-box-main">
        <div class="table-responsive">
            <table class="table table-striped">
                <thead>
                    <tr>
                        <th colspan="2">1. Target Drive Initialization (GPT + EFI + <span id="init-header-pool">zroot_backup</span>)</th>
                    </tr>
                </thead>
                <tbody>
                    <tr>
                        <td style="width: 25%;"><strong>Target Non-Boot Disk</strong></td>
                        <td>
                            <select id="select-target-disk" class="form-control" style="max-width: 350px; display: inline-block;">
                                <option value="">Scanning disks...</option>
                            </select>
                            <button class="btn btn-default" id="btn-refresh-probe" type="button" title="Rescan Disks">
                                <i class="fa fa-refresh fa-fw"></i>
                            </button>
                        </td>
                    </tr>
                    <tr>
                        <td style="width: 25%;"><strong>Swap Partition Size</strong></td>
                        <td>
                            <select id="select-swap-size" class="form-control" style="max-width: 240px;">
                                <option value="none">No Swap Partition</option>
                                <option value="2G" selected>2 GB Swap (Recommended)</option>
                                <option value="4G">4 GB Swap (4G)</option>
                            </select>
                        </td>
                    </tr>
                    <tr>
                        <td style="width: 25%;"><strong>Provision Target</strong></td>
                        <td>
                            <button class="btn btn-warning" id="btn-init-target" type="button">
                                <i class="fa fa-hdd-o fa-fw"></i> Format &amp; Initialize Target Drive
                            </button>
                            <span class="help-block" style="margin-bottom: 0; white-space: normal;">
                                Destroys all existing partitions on the selected target disk and creates a bootable EFI + ZFS pool (<code id="init-desc-pool">zroot_backup</code>).
                            </span>
                        </td>
                    </tr>
                </tbody>
            </table>
        </div>
    </div>
</div>
<div class="content-box">
    <div class="content-box-main">
        <div class="table-responsive">
            <table class="table table-striped">
                <thead>
                    <tr>
                        <th colspan="2">2. ZFS Boot Pool Clone &amp; Schedule</th>
                    </tr>
                </thead>
                <tbody>
                    <tr>
                        <td style="width: 25%;"><strong>Source Pool Health</strong></td>
                        <td><span id="source-health-badge" class="label label-default">Checking...</span></td>
                    </tr>
                    <tr>
                        <td><strong>Last Clone Run</strong></td>
                        <td>
                            <span id="last-run-info" style="display: inline-block; max-width: 650px; white-space: normal; word-break: break-word;">Checking...</span>
                        </td>
                    </tr>
                    <tr>
                        <td style="width: 25%;"><strong>Backup Pool Status</strong></td>
                        <td><span id="backup-pool-badge" class="label label-default">Checking...</span></td>
                    </tr>
                    <tr>
                        <td style="width: 25%;"><strong>Manual Clone / Sync</strong></td>
                        <td>
                            <button class="btn btn-primary" id="btn-run-sync" type="button">
                                <i class="fa fa-clone fa-fw"></i> Clone zroot to zroot_backup Now
                            </button>
                            <a href="/ui/cron" class="btn btn-default" style="margin-left: 10px;">
                                <i class="fa fa-clock-o fa-fw"></i> Configure Cron Schedule
                            </a>
                        </td>
                    </tr>
                    <tr>
                        <td style="width: 25%;"><strong>Operation Output</strong></td>
                        <td>
                            <pre id="dr-output" style="margin: 0; max-height: 300px; overflow-y: auto; white-space: pre-wrap; word-break: break-word;">Ready.</pre>
                        </td>
                    </tr>
                </tbody>
            </table>
        </div>
    </div>
</div>
<script>
var isFailoverMode = false;
var hasTargetPool = false;
var initPollTimer = null;
var syncPollTimer = null;

function setInitButtonRunning(running) {
    var $btn = $('#btn-init-target');
    if (running) {
        $btn.prop('disabled', true)
            .html('<i class="fa fa-spinner fa-spin fa-fw"></i> Formatting &amp; Initializing...');
    } else {
        var hasDisk = Boolean($('#select-target-disk').val());
        $btn.prop('disabled', !hasDisk)
            .html('<i class="fa fa-hdd-o fa-fw"></i> Format &amp; Initialize Target Drive');
    }
}

function setSyncButtonRunning(running) {
    var $btn = $('#btn-run-sync');
    if (running) {
        $btn.prop('disabled', true)
            .html('<i class="fa fa-spinner fa-spin fa-fw"></i> Syncing ZFS Boot Pool...');
    } else {
        $btn.prop('disabled', !hasTargetPool);
        if (isFailoverMode) {
            $btn.removeClass('btn-primary')
                .addClass('btn-warning')
                .html('<i class="fa fa-exclamation-circle fa-fw"></i> Clone zroot_backup to zroot Now');
        } else {
            $btn.removeClass('btn-warning')
                .addClass('btn-primary')
                .html('<i class="fa fa-clone fa-fw"></i> Clone zroot to zroot_backup Now');
        }
    }
}

function startInitPolling() {
    if (initPollTimer !== null) {
        return;
    }
    setInitButtonRunning(true);

    initPollTimer = setInterval(function() {
        ajaxCall('/api/disasterrecovery/service/initStatus', {}, function(data) {
            if (!data || typeof data !== 'object') {
                return;
            }
            $('#dr-output').text(JSON.stringify(data, null, 2));

            if (data.status === 'ok' || data.status === 'error') {
                clearInterval(initPollTimer);
                initPollTimer = null;
                setInitButtonRunning(false);
                refreshProbe();
            }
        });
    }, 1500);
}

function startSyncPolling() {
    if (syncPollTimer !== null) {
        return;
    }
    setSyncButtonRunning(true);

    syncPollTimer = setInterval(function() {
        ajaxCall('/api/disasterrecovery/service/syncStatus', {}, function(data) {
            if (!data) {
                return;
            }
            $('#dr-output').text(JSON.stringify(data, null, 2));
            if (data.last_run && data.message) {
                $('#last-run-info').text(data.last_run + ' — ' + data.message);
            }

            if (data.status === 'ok' || data.status === 'error') {
                clearInterval(syncPollTimer);
                syncPollTimer = null;
                setSyncButtonRunning(false);
                refreshProbe();
            }
        });
    }, 2500);
}

function refreshProbe() {
    if (syncPollTimer === null && initPollTimer === null) {
        $('#dr-output').text('Probing storage devices...');
    }
    ajaxCall('/api/disasterrecovery/service/status', {}, function(data, status) {
        if (syncPollTimer === null && initPollTimer === null) {
            $('#dr-output').text(JSON.stringify(data, null, 2));
        }
        if (data && data.result) {
            var res = data.result;
            isFailoverMode = Boolean(res.failover_active);
            hasTargetPool = Boolean(res.backup_pool_detected);

            var targetPoolLabel = isFailoverMode ? 'zroot' : 'zroot_backup';
            $('#init-header-pool').text(targetPoolLabel);
            $('#init-desc-pool').text(targetPoolLabel);

            var $sel = $('#select-target-disk');
            $sel.empty();
            if (res.candidate_disks && res.candidate_disks.length > 0) {
                $.each(res.candidate_disks, function(i, d) {
                    $sel.append($('<option></option>').val(d.device).text(d.device + ' (' + d.size + ' - ' + d.description + ')'));
                });
                if (initPollTimer === null) {
                    $('#btn-init-target').prop('disabled', false);
                }
            } else {
                $sel.append('<option value="">No non-boot disks detected</option>');
                $('#btn-init-target').prop('disabled', true);
            }

            if (res.backup_pool_detected) {
                $('#backup-pool-badge').removeClass('label-default label-warning').addClass('label-success')
                    .text('Detected (' + res.backup_pool_state + ')');
            } else {
                $('#backup-pool-badge').removeClass('label-default label-success').addClass('label-warning')
                    .text('Not Detected');
            }

            if (res.boot_health === 'ONLINE') {
                $('#source-health-badge').removeClass('label-default label-danger').addClass('label-success')
                    .text(res.boot_pool + ' (ONLINE)');
            } else {
                $('#source-health-badge').removeClass('label-default label-success').addClass('label-danger')
                    .text(res.boot_pool + ' (' + res.boot_health + ')');
            }

            if (res.last_run) {
                $('#last-run-info').text(res.last_run.last_run + ' — ' + res.last_run.message);
                if (res.last_run.status === 'running') {
                    $('#failover-alert').toggle(isFailoverMode);
                    startSyncPolling();
                    return;
                }
            }

            $('#failover-alert').toggle(isFailoverMode);
            setSyncButtonRunning(false);
        }
    });
}

$(document).ready(function() {
    refreshProbe();

    $('#btn-refresh-probe').click(function() {
        refreshProbe();
    });

    $('#btn-init-target').click(function() {
        var disk = $('#select-target-disk').val();
        var swap = $('#select-swap-size').val();
        var targetPool = isFailoverMode ? 'zroot' : 'zroot_backup';
        if (!disk) {
            $('#dr-output').text(JSON.stringify({
                status: 'error',
                message: 'No target non-boot disk selected or detected. Attach a spare disk and click Refresh.'
            }, null, 2));
            return;
        }
        if (!confirm('WARNING: This will permanently erase ALL data on /dev/' + disk + ' and initialize ' + targetPool + ' (Swap: ' + swap + '). Continue?')) {
            return;
        }
        setInitButtonRunning(true);
        $('#dr-output').text('Starting background initialization of /dev/' + disk + ' as ' + targetPool + ' (swap=' + swap + ')...');
        ajaxCall('/api/disasterrecovery/service/init', {disk: disk, swap: swap}, function(data, status) {
            $('#dr-output').text(JSON.stringify(data, null, 2));
            if (data && data.status === 'running') {
                startInitPolling();
            } else {
                setInitButtonRunning(false);
                refreshProbe();
            }
        });
    });

    $('#btn-run-sync').click(function() {
        var direction = isFailoverMode ? 'zroot_backup to zroot' : 'zroot to zroot_backup';
        setSyncButtonRunning(true);
        $('#dr-output').text('Starting background ZFS snapshot and send/receive (' + direction + ')...');
        ajaxCall('/api/disasterrecovery/service/sync', {}, function(data, status) {
            $('#dr-output').text(JSON.stringify(data, null, 2));
            if (data && data.status === 'running') {
                startSyncPolling();
            } else {
                setSyncButtonRunning(false);
                refreshProbe();
            }
        });
    });
});
</script>
