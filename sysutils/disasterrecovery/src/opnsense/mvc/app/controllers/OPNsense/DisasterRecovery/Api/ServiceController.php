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
            $response = trim((string)$backend->configdRun('disasterrecovery status'));
            $decoded = json_decode($response, true);
            if ($decoded === null) {
                return ['status' => 'error', 'message' => 'Invalid probe output', 'raw' => $response];
            }
            return ['status' => 'ok', 'result' => $decoded];
        }
        return ['status' => 'error', 'message' => 'POST required'];
    }

    public function initAction()
    {
        if ($this->request->isPost()) {
            $disk = preg_replace('/[^a-zA-Z0-9]/', '', $this->request->getPost('disk', 'string', ''));
            $swap = preg_replace('/[^a-zA-Z0-9]/', '', $this->request->getPost('swap', 'string', 'none'));
            if (empty($disk)) {
                return ['status' => 'error', 'message' => 'Target disk is required'];
            }
            $backend = new Backend();
            $response = trim((string)$backend->configdRun("disasterrecovery init {$disk} {$swap}"));
            $decoded = json_decode($response, true);
            if ($decoded === null) {
                return ['status' => 'error', 'message' => 'Empty or invalid response from configd', 'raw' => $response];
            }
            return $decoded;
        }
        return ['status' => 'error', 'message' => 'POST required'];
    }

    public function syncAction()
    {
        if ($this->request->isPost()) {
            $backend = new Backend();
            $response = trim((string)$backend->configdRun('disasterrecovery sync'));
            $decoded = json_decode($response, true);
            if ($decoded === null) {
                return ['status' => 'error', 'message' => 'Empty or invalid response from configd', 'raw' => $response];
            }
            return $decoded;
        }
        return ['status' => 'error', 'message' => 'POST required'];
    }
}
