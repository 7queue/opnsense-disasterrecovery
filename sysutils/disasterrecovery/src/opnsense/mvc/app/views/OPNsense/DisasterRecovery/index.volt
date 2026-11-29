<div id="failover-alert" class="alert alert-warning" style="display: none;">
    <strong><i class="fa fa-exclamation-triangle fa-fw"></i> Failover Mode Active:</strong>
    This system is currently booted from <code>zroot_backup</code>. To restore normal <code>zroot</code> naming after replacing your primary drive, either initialize the replacement disk as <code>zroot</code> from an OPNsense Live USB shell (<code>zpool import -f zroot_backup zroot</code>) or clone onto a fresh disk.
</div>
<div class="content-box" style="margin-bottom: 20px;">
    <div class="content-box-main">
        <div class="table-responsive">
            <table class="table table-striped">
                <thead>
                    <tr>
                        <th colspan="2">1. Target Drive Initialization (GPT + EFI + zroot_backup)</th>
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
                        <td><strong>Swap Partition Size</strong></td>
                        <td>
                            <select id="select-swap-size" class="form-control" style="max-width: 200px;">
                                <option value="none">No Swap Partition</option>
                                <option value="2G" selected>2 GB Swap (2G)</option>
                                <option value="4G">4 GB Swap (4G)</option>
                            </select>
                        </td>
                    </tr>
                    <tr>
                        <td><strong>Provision Target</strong></td>
                        <td>
                            <button class="btn btn-warning" id="btn-init-target" type="button">
                                <i class="fa fa-hdd-o fa-fw"></i> Format &amp; Initialize Target Drive
                            </button>
                            <span class="help-block" style="margin-bottom: 0;">
                                Destroys all existing partitions on the selected target disk and creates a bootable EFI + ZFS pool (<code>zroot_backup</code>).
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
                        <td><span id="last-run-info">Checking...</span></td>
                    </tr>
                    <tr>
                        <td style="width: 25%;"><strong>Backup Pool Status</strong></td>
                        <td><span id="backup-pool-badge" class="label label-default">Checking...</span></td>
                    </tr>
                    <tr>
                        <td><strong>Manual Clone / Sync</strong></td>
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
                        <td><strong>Operation Output</strong></td>
                        <td>
                            <pre id="dr-output" style="margin: 0; max-height: 300px; overflow-y: auto;">Ready.</pre>
                        </td>
                    </tr>
                </tbody>
            </table>
        </div>
    </div>
</div>

<script>
var isFailoverMode = false;

function refreshProbe() {
    $('#dr-output').text('Probing storage devices...');
    ajaxCall('/api/disasterrecovery/service/status', {}, function(data, status) {
        $('#dr-output').text(JSON.stringify(data, null, 2));
        if (data && data.result) {
            var res = data.result;
            isFailoverMode = Boolean(res.failover_active);

            var $sel = $('#select-target-disk');
            $sel.empty();
            if (res.candidate_disks && res.candidate_disks.length > 0) {
                $.each(res.candidate_disks, function(i, d) {
                    $sel.append($('<option></option>').val(d.device).text(d.device + ' (' + d.size + ' - ' + d.description + ')'));
                });
            } else {
                $sel.append($('<option></option>').val('').text('No non-boot disks detected'));
            }

            if (isFailoverMode) {
                $('#failover-alert').show();
                $('#btn-run-sync')
                    .removeClass('btn-primary')
                    .addClass('btn-warning')
                    .html('<i class="fa fa-exclamation-circle fa-fw"></i> Clone zroot_backup to zroot Now');
            } else {
                $('#failover-alert').hide();
                $('#btn-run-sync')
                    .removeClass('btn-warning')
                    .addClass('btn-primary')
                    .html('<i class="fa fa-clone fa-fw"></i> Clone zroot to zroot_backup Now');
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
            }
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
            alert('Please select a valid target disk first.');
            return;
        }
        if (!confirm('WARNING: This will permanently erase ALL data on /dev/' + disk + ' and initialize ' + targetPool + ' (Swap: ' + swap + '). Continue?')) {
            return;
        }
        $('#dr-output').text('Initializing /dev/' + disk + ' as ' + targetPool + ' with swap=' + swap + '... Please wait.');
        ajaxCall('/api/disasterrecovery/service/init', {disk: disk, swap: swap}, function(data, status) {
            $('#dr-output').text(JSON.stringify(data, null, 2));
            refreshProbe();
        });
    });

    $('#btn-run-sync').click(function() {
        var direction = isFailoverMode ? 'zroot_backup to zroot' : 'zroot to zroot_backup';
        $('#dr-output').text('Running recursive ZFS snapshot and send/receive (' + direction + ')... This may take a minute.');
        ajaxCall('/api/disasterrecovery/service/sync', {}, function(data, status) {
            $('#dr-output').text(JSON.stringify(data, null, 2));
            refreshProbe();
        });
    });
});
</script>
