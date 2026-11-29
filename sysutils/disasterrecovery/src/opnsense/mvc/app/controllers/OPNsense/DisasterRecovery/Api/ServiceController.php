<?php

namespace OPNsense\DisasterRecovery\Api;

use OPNsense\Base\ApiControllerBase;
use OPNsense\Core\Backend;

class ServiceController extends ApiControllerBase
{
    public function statusAction()
    {
        if ($this->request->isPost()) {
            $backend = new Backend();
            $response = trim($backend->configdRun('disasterrecovery status'));
            return ['status' => 'ok', 'result' => json_decode($response, true) ?? $response];
        }
        return ['status' => 'error', 'message' => 'POST required'];
    }
}
