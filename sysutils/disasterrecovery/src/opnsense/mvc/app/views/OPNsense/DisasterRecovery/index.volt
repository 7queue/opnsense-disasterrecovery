<div class="content-box">
    <div class="content-box-main">
        <div class="table-responsive">
            <table class="table table-striped">
                <thead>
                    <tr>
                        <th>Disaster Recovery Control Panel</th>
                    </tr>
                </thead>
                <tbody>
                    <tr>
                        <td>
                            <button class="btn btn-primary" id="btn-test-backend" type="button">
                                <i class="fa fa-play fa-fw"></i> Test Backend Probe
                            </button>
                            <pre id="backend-output" style="margin-top: 15px; display: none;"></pre>
                        </td>
                    </tr>
                </tbody>
            </table>
        </div>
    </div>
</div>

<script>
$(document).ready(function() {
    $('#btn-test-backend').click(function() {
        ajaxCall('/api/disasterrecovery/service/status', {}, function(data, status) {
            $('#backend-output').text(JSON.stringify(data, null, 2)).show();
        });
    });
});
</script>
