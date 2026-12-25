#requires -Version 5.1
# Copyright (C) 2026 BMJ Software
# YUMRAM is free software under the GNU GPL v3 or later (SPDX: GPL-3.0-or-later). See LICENSE. No warranty.
# 5.29.3 (Q-140, D-047): the page "What's on my PC" with a list as 5.29.0 saved it. The test itself is in KeepAdviceTest.ps1.
& (Join-Path $PSScriptRoot 'KeepAdviceTest.ps1') -Page
