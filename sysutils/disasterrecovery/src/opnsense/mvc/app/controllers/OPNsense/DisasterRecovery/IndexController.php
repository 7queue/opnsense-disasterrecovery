<?php

namespace OPNsense\DisasterRecovery;

class IndexController extends \OPNsense\Base\IndexController
{
    public function indexAction()
    {
        $this->view->pick('OPNsense/DisasterRecovery/index');
    }
}
