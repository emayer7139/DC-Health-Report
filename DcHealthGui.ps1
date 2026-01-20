Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# ============================
# Module load + catalog
# ============================
$script:modulePath = Join-Path $PSScriptRoot "Modules\DcHealth\DcHealth.psm1"

if (-not (Test-Path $script:modulePath)) {
    [System.Windows.Forms.MessageBox]::Show(
        "Module not found:`r`n$($script:modulePath)",
        "Missing Module",
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
    return
}

Import-Module $script:modulePath -Force

$script:catalog = Get-DcHealthTestCatalog
$catalog = $script:catalog

if (-not $catalog -or $catalog.Count -eq 0) {
    [System.Windows.Forms.MessageBox]::Show(
        "No tests returned by Get-DcHealthTestCatalog().",
        "No Tests",
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
    return
}

# ============================
# Form
# ============================
$form = New-Object System.Windows.Forms.Form
$form.Text = "DC Health Report"
$form.StartPosition = "CenterScreen"
$form.Size = New-Object System.Drawing.Size(980, 760)
$form.MinimumSize = New-Object System.Drawing.Size(980, 760)

# --- DC Name ---
$lblDc = New-Object System.Windows.Forms.Label
$lblDc.Text = "Domain Controller:"
$lblDc.Location = New-Object System.Drawing.Point(14, 16)
$lblDc.AutoSize = $true
$form.Controls.Add($lblDc)

$txtDc = New-Object System.Windows.Forms.TextBox
$txtDc.Location = New-Object System.Drawing.Point(140, 12)
$txtDc.Size = New-Object System.Drawing.Size(300, 24)
$form.Controls.Add($txtDc)

# --- Output Folder ---
$lblOut = New-Object System.Windows.Forms.Label
$lblOut.Text = "Output Folder:"
$lblOut.Location = New-Object System.Drawing.Point(470, 16)
$lblOut.AutoSize = $true
$form.Controls.Add($lblOut)

$txtOut = New-Object System.Windows.Forms.TextBox
$txtOut.Location = New-Object System.Drawing.Point(560, 12)
$txtOut.Size = New-Object System.Drawing.Size(320, 24)
$txtOut.Text = $PSScriptRoot
$form.Controls.Add($txtOut)

$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Text = "Browse..."
$btnBrowse.Location = New-Object System.Drawing.Point(890, 10)
$btnBrowse.Size = New-Object System.Drawing.Size(70, 28)
$form.Controls.Add($btnBrowse)

# --- Tests CheckedListBox ---
$grpTests = New-Object System.Windows.Forms.GroupBox
$grpTests.Text = "Select Tests"
$grpTests.Location = New-Object System.Drawing.Point(14, 50)
$grpTests.Size = New-Object System.Drawing.Size(460, 305)
$form.Controls.Add($grpTests)

$clb = New-Object System.Windows.Forms.CheckedListBox
$clb.Location = New-Object System.Drawing.Point(12, 24)
$clb.Size = New-Object System.Drawing.Size(435, 210)
$clb.CheckOnClick = $true
$grpTests.Controls.Add($clb)

foreach ($t in $catalog) {
    $label = "[{0}] {1}{2}" -f $t.Id, $t.Title, ($(if ($t.Heavy) { " (HEAVY)" } else { "" }))
    $idx = $clb.Items.Add($label)
    if ($t.DefaultQuick) { $clb.SetItemChecked($idx, $true) }
}

$btnQuick = New-Object System.Windows.Forms.Button
$btnQuick.Text = "Select Quick"
$btnQuick.Location = New-Object System.Drawing.Point(12, 235)
$btnQuick.Size = New-Object System.Drawing.Size(100, 28)
$grpTests.Controls.Add($btnQuick)

$btnAll = New-Object System.Windows.Forms.Button
$btnAll.Text = "Select All"
$btnAll.Location = New-Object System.Drawing.Point(120, 235)
$btnAll.Size = New-Object System.Drawing.Size(90, 28)
$grpTests.Controls.Add($btnAll)

$btnNone = New-Object System.Windows.Forms.Button
$btnNone.Text = "Clear"
$btnNone.Location = New-Object System.Drawing.Point(218, 235)
$btnNone.Size = New-Object System.Drawing.Size(70, 28)
$grpTests.Controls.Add($btnNone)

$lblHint = New-Object System.Windows.Forms.Label
$lblHint.AutoSize = $false
$lblHint.Location = New-Object System.Drawing.Point(12, 270)
$lblHint.Size = New-Object System.Drawing.Size(435, 45)
$lblHint.Text =
    "Tip: Select Quick checks the recommended tests. Select All checks everything. Clear unchecks all.`r`n" +
    "Full DCDIAG (/c) can be heavier. Use off-hours unless needed."
$grpTests.Controls.Add($lblHint)


# --- Run buttons ---
$btnRun = New-Object System.Windows.Forms.Button
$btnRun.Text = "Run Selected Tests"
$btnRun.Location = New-Object System.Drawing.Point(490, 60)
$btnRun.Size = New-Object System.Drawing.Size(180, 34)
$form.Controls.Add($btnRun)

$btnOpenReport = New-Object System.Windows.Forms.Button
$btnOpenReport.Text = "Open Report"
$btnOpenReport.Location = New-Object System.Drawing.Point(680, 60)
$btnOpenReport.Size = New-Object System.Drawing.Size(120, 34)
$btnOpenReport.Enabled = $false
$form.Controls.Add($btnOpenReport)

$btnOpenFolder = New-Object System.Windows.Forms.Button
$btnOpenFolder.Text = "Open Folder"
$btnOpenFolder.Location = New-Object System.Drawing.Point(810, 60)
$btnOpenFolder.Size = New-Object System.Drawing.Size(120, 34)
$form.Controls.Add($btnOpenFolder)

# --- Progress ---
$progress = New-Object System.Windows.Forms.ProgressBar
$progress.Location = New-Object System.Drawing.Point(490, 110)
$progress.Size = New-Object System.Drawing.Size(440, 18)
$progress.Minimum = 0
$progress.Maximum = 100
$form.Controls.Add($progress)

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Text = "Idle"
$lblStatus.Location = New-Object System.Drawing.Point(490, 135)
$lblStatus.AutoSize = $true
$form.Controls.Add($lblStatus)

# --- Results grid ---
$grpResults = New-Object System.Windows.Forms.GroupBox
$grpResults.Text = "Results"
$grpResults.Location = New-Object System.Drawing.Point(490, 160)
$grpResults.Size = New-Object System.Drawing.Size(470, 360)
$form.Controls.Add($grpResults)

$grid = New-Object System.Windows.Forms.DataGridView
$grid.Location = New-Object System.Drawing.Point(12, 22)
$grid.Size = New-Object System.Drawing.Size(445, 325)
$grid.ReadOnly = $true
$grid.AllowUserToAddRows = $false
$grid.AllowUserToDeleteRows = $false
$grid.RowHeadersVisible = $false
$grid.AutoSizeColumnsMode = "Fill"
$grpResults.Controls.Add($grid)

# --- Log output ---
$grpLog = New-Object System.Windows.Forms.GroupBox
$grpLog.Text = "Run Log"
$grpLog.Location = New-Object System.Drawing.Point(14, 340)
$grpLog.Size = New-Object System.Drawing.Size(460, 310)
$form.Controls.Add($grpLog)

$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Location = New-Object System.Drawing.Point(12, 22)
$txtLog.Size = New-Object System.Drawing.Size(435, 270)
$txtLog.Multiline = $true
$txtLog.ScrollBars = "Vertical"
$txtLog.ReadOnly = $true
$grpLog.Controls.Add($txtLog)

# ============================
# State / helpers
# ============================
$script:lastReportPath = $null

function LogLine {
    param([string]$Text)
    $txtLog.AppendText($Text + [Environment]::NewLine)
}

function SetUiRunningState {
    param([bool]$Running)

    $btnRun.Enabled    = -not $Running
    $btnBrowse.Enabled = -not $Running
    $btnQuick.Enabled  = -not $Running
    $btnAll.Enabled    = -not $Running
    $btnNone.Enabled   = -not $Running
    $clb.Enabled       = -not $Running
    $txtDc.Enabled     = -not $Running
    $txtOut.Enabled    = -not $Running
}

function GetSelectedTestIds {
    $ids = New-Object System.Collections.Generic.List[int]

    for ($i = 0; $i -lt $clb.Items.Count; $i++) {
        if ($clb.GetItemChecked($i)) {
            $ids.Add([int]$catalog[$i].Id) | Out-Null
        }
    }

    return $ids.ToArray()
}

function BuildResultsGrid {
    param(
        [Parameter(Mandatory)]
        $Results
    )

    $dt = New-Object System.Data.DataTable
    $dt.Columns.Add("Check")  | Out-Null
    $dt.Columns.Add("Status") | Out-Null
    $dt.Columns.Add("Notes")  | Out-Null

    foreach ($r in $Results) {
        $row = $dt.NewRow()
        $row["Check"]  = [string]$r.Name
        $row["Status"] = [string]$r.Status
        $row["Notes"]  = [string]$r.Notes
        $dt.Rows.Add($row) | Out-Null
    }

    $grid.DataSource = $dt

    foreach ($row in $grid.Rows) {
        $status = $row.Cells[1].Value
        if ($status -eq "PASS") {
            $row.DefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(215, 245, 221)
        }
        elseif ($status -eq "FAIL") {
            $row.DefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(255, 214, 214)
        }
        elseif ($status -eq "REVIEW") {
            $row.DefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(255, 242, 204)
        }
        else {
            $row.DefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(230, 230, 230)
        }
    }
}

# ============================
# Async runner (RunspacePool + polling timer)
# ============================
$script:queue = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()

$script:pool = $null
$script:psRunner = $null
$script:asyncHandle = $null

$script:pollTimer = New-Object System.Windows.Forms.Timer
$script:pollTimer.Interval = 150

$script:pollTimer.Add_Tick({
    # Drain queue messages
    $msg = $null
    while ($script:queue.TryDequeue([ref]$msg)) {
        if ($null -eq $msg) { continue }

        switch ($msg.Type) {
            "progress" {
                $progress.Value = [Math]::Min(100, [Math]::Max(0, [int]$msg.Percent))
                if ($msg.Text) {
                    $lblStatus.Text = [string]$msg.Text
                    LogLine ([string]$msg.Text)
                }
            }
            "log" {
                if ($msg.Text) { LogLine ([string]$msg.Text) }
            }
            "status" {
                if ($msg.Text) {
                    $lblStatus.Text = [string]$msg.Text
                    LogLine ([string]$msg.Text)
                }
            }
        }
    }

    # If done, finalize
    if ($script:asyncHandle -and $script:asyncHandle.IsCompleted) {
        $script:pollTimer.Stop()

        try {
            $output = $script:psRunner.EndInvoke($script:asyncHandle)

            $final = $null
            if ($output -and $output.Count -gt 0) {
                $final = $output[-1]
            }

            if ($final -and $final.Error) {
                $lblStatus.Text = "FAILED"
                LogLine ("ERROR: " + [string]$final.Error)

                [System.Windows.Forms.MessageBox]::Show(
                    "Run failed:`r`n$([string]$final.Error)",
                    "Error",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Error
                ) | Out-Null
            }
            else {
                $script:lastReportPath = $final.ReportPath
                $btnOpenReport.Enabled = $true

                BuildResultsGrid -Results $final.Results

                $progress.Value = 100
                $lblStatus.Text = "Done. Report saved."
                LogLine ("Saved: " + [string]$script:lastReportPath)
            }
        }
        catch {
            $lblStatus.Text = "FAILED"
            LogLine ("ERROR: " + $_.Exception.Message)

            [System.Windows.Forms.MessageBox]::Show(
                "Run failed:`r`n$($_.Exception.Message)",
                "Error",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
        }
        finally {
            SetUiRunningState -Running $false

            if ($script:psRunner) { try { $script:psRunner.Dispose() } catch {} }
            if ($script:pool)     { try { $script:pool.Close() } catch {}; try { $script:pool.Dispose() } catch {} }

            $script:psRunner = $null
            $script:pool = $null
            $script:asyncHandle = $null
        }
    }
})

# ============================
# Events
# ============================
$btnBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Select output folder for HTML reports"
    $dlg.SelectedPath = $txtOut.Text

    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtOut.Text = $dlg.SelectedPath
    }
})

$btnQuick.Add_Click({
    for ($i = 0; $i -lt $catalog.Count; $i++) {
        $clb.SetItemChecked($i, [bool]$catalog[$i].DefaultQuick)
    }
})

$btnAll.Add_Click({
    for ($i = 0; $i -lt $clb.Items.Count; $i++) {
        $clb.SetItemChecked($i, $true)
    }
})

$btnNone.Add_Click({
    for ($i = 0; $i -lt $clb.Items.Count; $i++) {
        $clb.SetItemChecked($i, $false)
    }
})

$btnOpenFolder.Add_Click({
    $path = $txtOut.Text
    if ([string]::IsNullOrWhiteSpace($path) -or -not (Test-Path $path)) {
        [System.Windows.Forms.MessageBox]::Show(
            "Output folder does not exist.",
            "Info",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
        return
    }

    Start-Process explorer.exe $path | Out-Null
})

$btnOpenReport.Add_Click({
    if ($script:lastReportPath -and (Test-Path $script:lastReportPath)) {
        Start-Process $script:lastReportPath | Out-Null
    }
})

$btnRun.Add_Click({
    $txtLog.Clear()
    $grid.DataSource = $null
    $btnOpenReport.Enabled = $false
    $script:lastReportPath = $null
    $progress.Value = 0
    $lblStatus.Text = "Starting..."

    $dc = $txtDc.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($dc)) {
        [System.Windows.Forms.MessageBox]::Show(
            "Please enter a DC name.",
            "Missing DC",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
        return
    }

    $outDir = $txtOut.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($outDir)) {
        [System.Windows.Forms.MessageBox]::Show(
            "Please select an output folder.",
            "Missing Output Folder",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
        return
    }

    if (-not (Test-Path $outDir)) {
        [System.Windows.Forms.MessageBox]::Show(
            "Output folder does not exist.",
            "Invalid Output Folder",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
        return
    }

    [int[]]$ids = GetSelectedTestIds
    if ($ids.Length -eq 0) {
        [System.Windows.Forms.MessageBox]::Show(
            "Select at least one test.",
            "No Tests Selected",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
        return
    }

    # Heavy test prompt if dcdiag /c selected (Id 9)
    if ($ids -contains 9) {
        $resp = [System.Windows.Forms.MessageBox]::Show(
            "You selected Full DCDIAG (/c). This can be heavier than the other checks.`r`n`r`nRun it anyway?",
            "Heavy Test Selected",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($resp -ne [System.Windows.Forms.DialogResult]::Yes) {
            return
        }
    }

    # Build async runner
    try {
        SetUiRunningState -Running $true

        LogLine ("DC: " + $dc)
        LogLine ("Output: " + $outDir)
        LogLine ("Tests: " + ($ids -join ", "))
        LogLine "----------------------------------------"

        # New queue for this run
        $script:queue = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()

        $script:pool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1, 1)
        $script:pool.Open()

        $script:psRunner = [System.Management.Automation.PowerShell]::Create()
        $script:psRunner.RunspacePool = $script:pool

        $runnerScript = @'
param(
    [string]$DcName,
    [string]$OutDir,
    [int[]]$TestIds,
    [string]$ModulePath,
    $QueueObj
)

try {
    $QueueObj.Enqueue([pscustomobject]@{ Type = "status"; Text = "Initializing..." }) | Out-Null

    Import-Module $ModulePath -Force

    if (-not $TestIds -or $TestIds.Length -eq 0) {
        return [pscustomobject]@{ ReportPath = $null; Results = @(); Error = "No tests were selected." }
    }

    $collected = Get-Date
    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $safeDc = ($DcName -replace '[\\/:*?"<>|]', '_')
    $reportPath = Join-Path $OutDir ("results_{0}_{1}.html" -f $safeDc, $timestamp)

    $catalog = Get-DcHealthTestCatalog
    $selectedItems = $catalog | Where-Object { $TestIds -contains $_.Id }

    $results = New-Object System.Collections.Generic.List[object]

    $total = $TestIds.Length
    $done = 0

    foreach ($id in $TestIds) {
        $done++
        $pct = [int](($done / [double]$total) * 100)

        $QueueObj.Enqueue([pscustomobject]@{ Type = "progress"; Percent = $pct; Text = "Running test $id of $total" }) | Out-Null

        $res = Invoke-DcHealthTestById -Id $id -DcName $DcName
        $results.Add($res) | Out-Null

        $QueueObj.Enqueue([pscustomobject]@{ Type = "log"; Text = ("Completed: {0} -> {1}" -f $res.Name, $res.Status) }) | Out-Null
    }

    $QueueObj.Enqueue([pscustomobject]@{ Type = "progress"; Percent = 100; Text = "Generating HTML report..." }) | Out-Null

    $html = New-DcHealthReportHtml -DcName $DcName -Collected $collected -SelectedCatalogItems $selectedItems -Results $results
    Set-Content -Path $reportPath -Value $html -Encoding UTF8

    return [pscustomobject]@{
        ReportPath = $reportPath
        Results    = $results
        Error      = $null
    }
}
catch {
    $msg = $_.Exception.Message
    try { $QueueObj.Enqueue([pscustomobject]@{ Type = "log"; Text = ("ERROR: " + $msg) }) | Out-Null } catch {}
    return [pscustomobject]@{ ReportPath = $null; Results = @(); Error = $msg }
}
'@

        $null = $script:psRunner.AddScript($runnerScript)
        $null = $script:psRunner.AddArgument($dc)
        $null = $script:psRunner.AddArgument($outDir)
        $null = $script:psRunner.AddArgument([int[]]@($ids))
        $null = $script:psRunner.AddArgument($script:modulePath)
        $null = $script:psRunner.AddArgument($script:queue)

        $script:asyncHandle = $script:psRunner.BeginInvoke()

        $script:pollTimer.Start()
    }
    catch {
        SetUiRunningState -Running $false

        [System.Windows.Forms.MessageBox]::Show(
            "Failed to start run:`r`n$($_.Exception.Message)",
            "Error",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    }
})

# ============================
# Run UI
# ============================
[System.Windows.Forms.Application]::Run($form)
