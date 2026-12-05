<?php
/*
 * Copyright (C) 2026 Steven Tiberius Queue <7queue@gmail.com>
 * Co-developed with Gemini
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are met:
 *
 * 1. Redistributions of source code must retain the above copyright notice,
 *    this list of conditions and the following disclaimer.
 *
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES,
 * INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY
 * AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
 * AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY,
 * OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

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
            if (!in_array($swap, ['none', '2G', '4G'], true)) {
                return ['status' => 'error', 'message' => 'Invalid swap partition size'];
            }

            $backend = new Backend();
            $curRaw = trim((string)$backend->configdRun('disasterrecovery init_status'));
            $curDecoded = json_decode($curRaw, true);
            if (is_array($curDecoded) && ($curDecoded['status'] ?? '') === 'running') {
                return [
                    'status' => 'running',
                    'message' => $curDecoded['message'] ?? 'Target drive initialization is already in progress.'
                ];
            }

            $response = trim((string)$backend->configdRun("disasterrecovery init {$disk} {$swap}"));
            if ($response !== 'OK') {
                return [
                    'status' => 'error',
                    'message' => 'Failed to start background initialization via configd',
                    'raw' => $response
                ];
            }

            return [
                'status' => 'running',
                'message' => "Started background initialization of /dev/{$disk} (swap={$swap})..."
            ];
        }
        return ['status' => 'error', 'message' => 'POST required'];
    }

    public function initStatusAction()
    {
        $backend = new Backend();
        $response = trim((string)$backend->configdRun('disasterrecovery init_status'));
        if ($response === '') {
            return ['status' => 'running', 'message' => 'Waiting for status update...'];
        }
        $decoded = json_decode($response, true);
        if (!is_array($decoded)) {
            return ['status' => 'error', 'message' => 'Invalid init status output', 'raw' => $response];
        }
        return $decoded;
    }

    public function syncAction()
    {
        if ($this->request->isPost()) {
            $backend = new Backend();

            $curRaw = trim((string)$backend->configdRun('disasterrecovery sync_status'));
            $curDecoded = json_decode($curRaw, true);
            if (is_array($curDecoded) && ($curDecoded['status'] ?? '') === 'running') {
                return [
                    'status' => 'running',
                    'message' => $curDecoded['message'] ?? 'ZFS boot pool synchronization is already in progress.'
                ];
            }

            $response = trim((string)$backend->configdRun('disasterrecovery sync'));
            if ($response !== 'OK') {
                return [
                    'status' => 'error',
                    'message' => 'Failed to start background sync via configd',
                    'raw' => $response
                ];
            }

            return [
                'status' => 'running',
                'message' => 'Started ZFS boot pool synchronization in background.'
            ];
        }
        return ['status' => 'error', 'message' => 'POST required'];
    }

    public function syncStatusAction()
    {
        $backend = new Backend();
        $response = trim((string)$backend->configdRun('disasterrecovery sync_status'));
        if ($response === '') {
            return ['status' => 'running', 'message' => 'Waiting for sync status update...'];
        }
        $decoded = json_decode($response, true);
        if (!is_array($decoded)) {
            return ['status' => 'error', 'message' => 'Invalid sync status output', 'raw' => $response];
        }
        return $decoded;
    }
}
