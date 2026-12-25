#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-140, Q-141, D-047): "Look this item up again" from scratch takes "Keep" from nothing the scan protects, and calls no
# service of Windows fine to turn off. The test itself is in KeepAdviceTest.ps1.
& (Join-Path $PSScriptRoot 'KeepAdviceTest.ps1') -Scratch
