Set-StrictMode -Version Latest

function HtmlEncode {
    param([string]$Text)
    return [System.Net.WebUtility]::HtmlEncode($Text)
}

function StatusHtml {
    param(
        [ValidateSet("PASS","FAIL","REVIEW","UNKNOWN")]
        [string]$Status
    )

    switch ($Status) {
        "PASS"    { return "<span class='badge pass'>PASS</span>" }
        "FAIL"    { return "<span class='badge fail'>FAIL</span>" }
        "REVIEW"  { return "<span class='badge review'>REVIEW</span>" }
        default   { return "<span class='badge unknown'>UNKNOWN</span>" }
    }
}

function Resolve-Tool {
    param([Parameter(Mandatory)] [string]$ExeName)

    $cmd = Get-Command $ExeName -ErrorAction SilentlyContinue
    if (-not $cmd) {
        throw "Required tool not found: $ExeName. Install RSAT / AD DS tools on this machine."
    }
    return $cmd.Source
}

function Invoke-External {
    param(
        [Parameter(Mandatory)] [string]$ExePath,
        [Parameter(Mandatory)] [string[]]$Args
    )

    $ok = $true
    $text = ""

    try {
        $out = & $ExePath @Args 2>&1
        $text = ($out | Out-String).TrimEnd()
        if ([string]::IsNullOrWhiteSpace($text)) { $text = "<no output>" }
    }
    catch {
        $ok = $false
        $text = "ERROR: $($_.Exception.Message)"
    }

    return [pscustomobject]@{
        Ok      = $ok
        Output  = $text
        Command = ($ExePath + " " + ($Args -join " "))
    }
}

function DcDiagPassFail {
    param(
        [Parameter(Mandatory)] [string]$Text,
        [Parameter(Mandatory)] [bool]$CommandOk
    )

    if (-not $CommandOk) { return "UNKNOWN" }

    if ($Text -match '(?i)\bfailed\b' -or $Text -match '(?i)fail(ed)?\s+test') {
        return "FAIL"
    }

    return "PASS"
}

function New-ResultObject {
    param(
        [Parameter(Mandatory)] [string]$Name,
        [Parameter(Mandatory)] [ValidateSet("PASS","FAIL","REVIEW","UNKNOWN")] [string]$Status,
        [Parameter(Mandatory)] [string]$Notes,
        [Parameter(Mandatory)] [string]$BodyHtml
    )

    return [pscustomobject]@{
        Name   = $Name
        Status = $Status
        Notes  = $Notes
        Body   = $BodyHtml
    }
}

function Get-DcHealthTestCatalog {
    # Heavy = should generally be avoided during peak hours unless needed
    # DefaultQuick = selected by "Quick"
    return @(
        [pscustomobject]@{ Id = 1;  Title = "Ping (Test-Connection)";                             Heavy = $false; DefaultQuick = $true  }
        [pscustomobject]@{ Id = 2;  Title = "Ports (53, 88, 389, 445, 135)";                      Heavy = $false; DefaultQuick = $true  }
        [pscustomobject]@{ Id = 3;  Title = "SYSVOL + NETLOGON (UNC share access)";               Heavy = $false; DefaultQuick = $true  }
        [pscustomobject]@{ Id = 4;  Title = "Services (NTDS, DNS, Netlogon, KDC, W32Time, DFSR)"; Heavy = $false; DefaultQuick = $true  }
        [pscustomobject]@{ Id = 5;  Title = "Replication summary (repadmin /replsummary)";       Heavy = $false; DefaultQuick = $true  }
        [pscustomobject]@{ Id = 6;  Title = "Replication detail (repadmin /showrepl <dc>)";      Heavy = $false; DefaultQuick = $true  }
        [pscustomobject]@{ Id = 7;  Title = "Replication queue (repadmin /queue <dc>)";          Heavy = $false; DefaultQuick = $true  }
        [pscustomobject]@{ Id = 8;  Title = "Time status (w32tm /query /status /computer:<dc>)"; Heavy = $false; DefaultQuick = $true  }
        [pscustomobject]@{ Id = 9;  Title = "Full DCDIAG (dcdiag /c /s:<dc>)";                    Heavy = $true;  DefaultQuick = $false }
        [pscustomobject]@{ Id = 10; Title = "DCDIAG DNS (dcdiag /test:DNS /s:<dc>)";              Heavy = $false; DefaultQuick = $true  }
    )
}

function Invoke-TestPing {
    param([Parameter(Mandatory)] [string]$DcName)

    $pingPass = $false
    $detail = ""

    try {
        $pingPass = Test-Connection -ComputerName $DcName -Count 2 -Quiet -ErrorAction Stop
        $detail = if ($pingPass) { "Ping succeeded (2 attempts)" } else { "Ping failed" }
    }
    catch {
        $pingPass = $false
        $detail = "ERROR: $($_.Exception.Message)"
    }

    $status = if ($pingPass) { "PASS" } else { "FAIL" }

    $body = @"
<div class="section">
  <h3>Ping (Test-Connection)</h3>
  <table>
    <tr><th>Test</th><th>Status</th><th>Detail</th></tr>
    <tr>
      <td>Test-Connection ($(HtmlEncode $DcName))</td>
      <td>$(StatusHtml $status)</td>
      <td>$(HtmlEncode $detail)</td>
    </tr>
  </table>
</div>
"@

    return New-ResultObject -Name "Ping (Test-Connection)" -Status $status -Notes $detail -BodyHtml $body
}

function Invoke-TestPorts {
    param([Parameter(Mandatory)] [string]$DcName)

    $ports = @(
        @{ Name = "DNS";      Port = 53  }
        @{ Name = "Kerberos"; Port = 88  }
        @{ Name = "LDAP";     Port = 389 }
        @{ Name = "SMB";      Port = 445 }
        @{ Name = "RPC";      Port = 135 }
    )

    $portResults = @()

    foreach ($p in $ports) {
        $ok = $false
        $detail = ""

        try {
            $r = Test-NetConnection -ComputerName $DcName -Port $p.Port -WarningAction SilentlyContinue -ErrorAction Stop
            $ok = [bool]$r.TcpTestSucceeded
            $detail = "TcpTestSucceeded=$ok; RemoteAddress=$($r.RemoteAddress)"
        }
        catch {
            $ok = $false
            $detail = "ERROR: $($_.Exception.Message)"
        }

        $portResults += [pscustomobject]@{
            Service = $p.Name
            Port    = $p.Port
            Passed  = $ok
            Detail  = $detail
        }
    }

    # IMPORTANT: force array so .Count always exists in PowerShell 7
    $failedPorts = @($portResults | Where-Object { -not $_.Passed })
    $pass = ($failedPorts.Count -eq 0)

    $status = if ($pass) { "PASS" } else { "FAIL" }

    $rows = ($portResults | ForEach-Object {
        $s = if ($_.Passed) { StatusHtml "PASS" } else { StatusHtml "FAIL" }
        "<tr><td>$($_.Service)</td><td>$($_.Port)</td><td>$s</td><td><code>$(HtmlEncode $_.Detail)</code></td></tr>"
    }) -join "`n"

    $body = @"
<div class="section">
  <h3>Ports (Test-NetConnection)</h3>
  <table>
    <tr><th>Service</th><th>Port</th><th>Status</th><th>Detail</th></tr>
    $rows
  </table>
</div>
"@

    return New-ResultObject -Name "Ports (53, 88, 389, 445, 135)" -Status $status -Notes "TCP checks to common AD ports" -BodyHtml $body
}

function Invoke-TestSysvolNetlogon {
    param([Parameter(Mandatory)] [string]$DcName)

    $sysvolPath = "\\$DcName\SYSVOL"
    $netlogonPath = "\\$DcName\NETLOGON"

    $sysvolOk = $false
    $netlogonOk = $false
    $sysvolDetail = ""
    $netlogonDetail = ""

    try {
        $sysvolOk = Test-Path -Path $sysvolPath -ErrorAction Stop
        $sysvolDetail = if ($sysvolOk) { "Accessible: $sysvolPath" } else { "Not accessible: $sysvolPath" }
    }
    catch {
        $sysvolOk = $false
        $sysvolDetail = "ERROR: $($_.Exception.Message)"
    }

    try {
        $netlogonOk = Test-Path -Path $netlogonPath -ErrorAction Stop
        $netlogonDetail = if ($netlogonOk) { "Accessible: $netlogonPath" } else { "Not accessible: $netlogonPath" }
    }
    catch {
        $netlogonOk = $false
        $netlogonDetail = "ERROR: $($_.Exception.Message)"
    }

    $status = if ($sysvolOk -and $netlogonOk) { "PASS" } else { "FAIL" }
    $notes  = if ($status -eq "PASS") { "SYSVOL and NETLOGON accessible" } else { "One or more shares not accessible" }

    $body = @"
<div class="section">
  <h3>SYSVOL and NETLOGON</h3>
  <table>
    <tr><th>Path</th><th>Status</th><th>Detail</th></tr>
    <tr>
      <td><code>$(HtmlEncode $sysvolPath)</code></td>
      <td>$(StatusHtml $(if($sysvolOk){"PASS"}else{"FAIL"}))</td>
      <td>$(HtmlEncode $sysvolDetail)</td>
    </tr>
    <tr>
      <td><code>$(HtmlEncode $netlogonPath)</code></td>
      <td>$(StatusHtml $(if($netlogonOk){"PASS"}else{"FAIL"}))</td>
      <td>$(HtmlEncode $netlogonDetail)</td>
    </tr>
  </table>
</div>
"@

    return New-ResultObject -Name "SYSVOL + NETLOGON availability" -Status $status -Notes $notes -BodyHtml $body
}

function Invoke-TestServices {
    param([Parameter(Mandatory)] [string]$DcName)

    $servicesToCheck = @(
        @{ Name = "NTDS";     Label = "NTDS (AD DS)" }
        @{ Name = "DNS";      Label = "DNS" }
        @{ Name = "Netlogon"; Label = "Netlogon" }
        @{ Name = "KDC";      Label = "KDC" }
        @{ Name = "W32Time";  Label = "W32Time" }
        @{ Name = "DFSR";     Label = "DFSR (SYSVOL via DFSR)" }
    )

    $serviceResults = @()

    # Create a DCOM CIM session once (no WinRM required)
    $cim = $null
    try {
        $cimOpt = New-CimSessionOption -Protocol Dcom
        $cim = New-CimSession -ComputerName $DcName -SessionOption $cimOpt -ErrorAction Stop
    }
    catch {
        $cim = $null
    }

    foreach ($svc in $servicesToCheck) {
        $statusText = "UNKNOWN"
        $passed = $false
        $detail = ""

        try {
            if (-not $cim) { throw "DCOM CIM session could not be created." }

            $filter = "Name='$($svc.Name)'"
            $s = Get-CimInstance -ClassName Win32_Service -CimSession $cim -Filter $filter -ErrorAction Stop

            if (-not $s) {
                $statusText = "NOT FOUND"
                $passed = $false
                $detail = "Service not found"
            }
            else {
                $statusText = $s.State
                $passed = ($s.State -eq "Running")
                $detail = "State=$($s.State); StartMode=$($s.StartMode)"
            }
        }
        catch {
            $statusText = "NOT FOUND / ERROR"
            $passed = $false
            $detail = "ERROR: $($_.Exception.Message)"
        }

        $serviceResults += [pscustomobject]@{
            Service = $svc.Label
            Name    = $svc.Name
            Passed  = $passed
            Status  = $statusText
            Detail  = $detail
        }
    }

    if ($cim) {
        $cim | Remove-CimSession -ErrorAction SilentlyContinue
    }

    # IMPORTANT: force array so .Count always exists in PowerShell 7
    $failedSvcs = @($serviceResults | Where-Object { -not $_.Passed })
    $pass = ($failedSvcs.Count -eq 0)

    $status = if ($pass) { "PASS" } else { "FAIL" }
    $notes  = if ($status -eq "PASS") { "All checked services running" } else { "One or more services not running" }

    $rows = ($serviceResults | ForEach-Object {
        $s = if ($_.Passed) { StatusHtml "PASS" } else { StatusHtml "FAIL" }
        "<tr><td>$($_.Service)</td><td><code>$($_.Name)</code></td><td>$s</td><td><code>$(HtmlEncode $_.Detail)</code></td></tr>"
    }) -join "`n"

    $body = @"
<div class="section">
  <h3>Key Services</h3>
  <table>
    <tr><th>Service</th><th>Name</th><th>Status</th><th>Detail</th></tr>
    $rows
  </table>
</div>
"@

    return New-ResultObject -Name "Key DC services running" -Status $status -Notes $notes -BodyHtml $body
}


function Invoke-TestReplSummary {
    $repadmin = Resolve-Tool "repadmin.exe"
    $cmd = Invoke-External -ExePath $repadmin -Args @("/replsummary")

    $status = "UNKNOWN"

    try {
        $failsFound = $false
        $parsedAny = $false

        foreach ($line in ($cmd.Output -split "`r?`n")) {
            if ($line -match '^\s*\S+\s+\S+\s+(\d+)\s*/\s*(\d+)\s+(\d+)\s*') {
                $parsedAny = $true
                $fails = [int]$Matches[1]
                if ($fails -gt 0) { $failsFound = $true; break }
            }
        }

        if (-not $cmd.Ok)        { $status = "UNKNOWN" }
        elseif (-not $parsedAny) { $status = "REVIEW" }
        elseif ($failsFound)     { $status = "FAIL" }
        else                     { $status = "PASS" }
    }
    catch {
        $status = "UNKNOWN"
    }

    $body = @"
<div class="section">
  <h3>Replication Summary (repadmin /replsummary)</h3>
  <div><b>Status:</b> $(StatusHtml $status)</div>
  <pre>$(HtmlEncode $cmd.Output)</pre>
</div>
"@

    return New-ResultObject -Name "repadmin /replsummary" -Status $status -Notes "Forest replication summary" -BodyHtml $body
}

function Invoke-TestShowRepl {
    param([Parameter(Mandatory)] [string]$DcName)

    $repadmin = Resolve-Tool "repadmin.exe"
    $cmd = Invoke-External -ExePath $repadmin -Args @("/showrepl", $DcName)

    $status = "UNKNOWN"

    try {
        if (-not $cmd.Ok) {
            $status = "UNKNOWN"
        } else {
            $nonZeroError = $false
            $foundAny = $false

            foreach ($line in ($cmd.Output -split "`r?`n")) {
                if ($line -match '(?i)Last\s+error\s*:\s*(\d+)') {
                    $foundAny = $true
                    $errCode = [int]$Matches[1]
                    if ($errCode -ne 0) { $nonZeroError = $true; break }
                }
            }

            if (-not $foundAny)    { $status = "REVIEW" }
            elseif ($nonZeroError) { $status = "FAIL" }
            else                   { $status = "PASS" }
        }
    }
    catch {
        $status = "UNKNOWN"
    }

    $body = @"
<div class="section">
  <h3>Replication Detail (repadmin /showrepl $(HtmlEncode $DcName))</h3>
  <div><b>Status:</b> $(StatusHtml $status)</div>
  <pre>$(HtmlEncode $cmd.Output)</pre>
</div>
"@

    return New-ResultObject -Name "repadmin /showrepl <dc>" -Status $status -Notes "Per-DC replication partners and last errors" -BodyHtml $body
}

function Invoke-TestReplQueue {
    param([Parameter(Mandatory)] [string]$DcName)

    $repadmin = Resolve-Tool "repadmin.exe"
    $cmd = Invoke-External -ExePath $repadmin -Args @("/queue", $DcName)

    $status = "UNKNOWN"

    try {
        if (-not $cmd.Ok) {
            $status = "UNKNOWN"
        }
        elseif ($cmd.Output -match '(?i)No\s+pending\s+replication\s+operations') {
            $status = "PASS"
        }
        else {
            $status = "REVIEW"
        }
    }
    catch {
        $status = "UNKNOWN"
    }

    $body = @"
<div class="section">
  <h3>Replication Queue (repadmin /queue $(HtmlEncode $DcName))</h3>
  <div><b>Status:</b> $(StatusHtml $status)</div>
  <pre>$(HtmlEncode $cmd.Output)</pre>
</div>
"@

    return New-ResultObject -Name "repadmin /queue <dc>" -Status $status -Notes "Pending replication operations" -BodyHtml $body
}

function Invoke-TestW32tm {
    param([Parameter(Mandatory)] [string]$DcName)

    $w32tm = Resolve-Tool "w32tm.exe"
    $cmd = Invoke-External -ExePath $w32tm -Args @("/query", "/status", "/computer:$DcName")

    $status = "UNKNOWN"

    try {
        if (-not $cmd.Ok) {
            $status = "UNKNOWN"
        }
        elseif ($cmd.Output -match '(?i)Last\s+Successful\s+Sync\s+Time') {
            $status = "PASS"
        }
        else {
            $status = "REVIEW"
        }
    }
    catch {
        $status = "UNKNOWN"
    }

    $body = @"
<div class="section">
  <h3>Time Sync (w32tm /query /status /computer:$(HtmlEncode $DcName))</h3>
  <div><b>Status:</b> $(StatusHtml $status)</div>
  <pre>$(HtmlEncode $cmd.Output)</pre>
</div>
"@

    return New-ResultObject -Name "w32tm /query /status" -Status $status -Notes "Time sync status" -BodyHtml $body
}

function Invoke-TestDcDiagFull {
    param([Parameter(Mandatory)] [string]$DcName)

    $dcdiag = Resolve-Tool "dcdiag.exe"
    $cmd = Invoke-External -ExePath $dcdiag -Args @("/c", "/s:$DcName")

    $status = DcDiagPassFail -Text $cmd.Output -CommandOk $cmd.Ok

    $body = @"
<div class="section">
  <h3>DCDIAG Full (dcdiag /c /s:$(HtmlEncode $DcName))</h3>
  <div><b>Status:</b> $(StatusHtml $status)</div>
  <pre>$(HtmlEncode $cmd.Output)</pre>
</div>
"@

    return New-ResultObject -Name "dcdiag /c" -Status $status -Notes "Full DC diagnostics" -BodyHtml $body
}

function Invoke-TestDcDiagDns {
    param([Parameter(Mandatory)] [string]$DcName)

    $dcdiag = Resolve-Tool "dcdiag.exe"
    $cmd = Invoke-External -ExePath $dcdiag -Args @("/test:DNS", "/s:$DcName")

    $status = DcDiagPassFail -Text $cmd.Output -CommandOk $cmd.Ok

    $body = @"
<div class="section">
  <h3>DCDIAG DNS (dcdiag /test:DNS /s:$(HtmlEncode $DcName))</h3>
  <div><b>Status:</b> $(StatusHtml $status)</div>
  <pre>$(HtmlEncode $cmd.Output)</pre>
</div>
"@

    return New-ResultObject -Name "dcdiag /test:DNS" -Status $status -Notes "DNS-specific diagnostics" -BodyHtml $body
}

function Invoke-DcHealthTestById {
    param(
        [Parameter(Mandatory)] [int]$Id,
        [Parameter(Mandatory)] [string]$DcName
    )

    switch ($Id) {
        1  { return Invoke-TestPing -DcName $DcName }
        2  { return Invoke-TestPorts -DcName $DcName }
        3  { return Invoke-TestSysvolNetlogon -DcName $DcName }
        4  { return Invoke-TestServices -DcName $DcName }
        5  { return Invoke-TestReplSummary }
        6  { return Invoke-TestShowRepl -DcName $DcName }
        7  { return Invoke-TestReplQueue -DcName $DcName }
        8  { return Invoke-TestW32tm -DcName $DcName }
        9  { return Invoke-TestDcDiagFull -DcName $DcName }
        10 { return Invoke-TestDcDiagDns -DcName $DcName }
        default { throw "Unknown test Id: $Id" }
    }
}

function New-DcHealthReportHtml {
    param(
        [Parameter(Mandatory)] [string]$DcName,
        [Parameter(Mandatory)] [datetime]$Collected,
        [Parameter(Mandatory)] [object[]]$SelectedCatalogItems,
        [Parameter(Mandatory)] [object[]]$Results
    )

    $selectedText = ($SelectedCatalogItems | ForEach-Object { "$($_.Id): $($_.Title)" }) -join " | "

    $summaryRows = ($Results | ForEach-Object {
        "<tr><td>$(HtmlEncode $_.Name)</td><td>$(StatusHtml $_.Status)</td><td>$(HtmlEncode $_.Notes)</td></tr>"
    }) -join "`n"

    $sectionsHtml = ($Results | ForEach-Object { $_.Body }) -join "`n"

    return @"
<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8">
  <title>DC Health Report - $(HtmlEncode $DcName)</title>
  <style>
    body { font-family: Segoe UI, Arial, sans-serif; margin: 20px; }
    h2, h3 { margin-bottom: 8px; }
    table { border-collapse: collapse; width: 100%; margin-top: 8px; }
    th, td { border: 1px solid #ddd; padding: 8px; vertical-align: top; }
    th { background: #f2f2f2; text-align: left; }
    .meta { margin: 10px 0 16px 0; }
    .badge { padding: 3px 8px; border-radius: 6px; font-weight: 600; font-size: 12px; display: inline-block; }
    .pass { background: #d7f5dd; border: 1px solid #68c57c; }
    .fail { background: #ffd6d6; border: 1px solid #e35b5b; }
    .review { background: #fff2cc; border: 1px solid #d6b656; }
    .unknown { background: #e6e6e6; border: 1px solid #a6a6a6; }
    pre { background: #f7f7f7; padding: 12px; border: 1px solid #ddd; overflow-x: auto; white-space: pre-wrap; }
    code { font-family: Consolas, monospace; font-size: 12px; }
    .section { margin-top: 18px; }
  </style>
</head>

<body>
  <h2>DC Health Report</h2>

  <div class="meta">
    <b>DC:</b> $(HtmlEncode $DcName)<br>
    <b>Collected:</b> $($Collected.ToString("yyyy-MM-dd HH:mm:ss"))<br>
    <b>Selected Tests:</b> $(HtmlEncode $selectedText)
  </div>

  <h3>Summary</h3>
  <table>
    <tr><th>Check</th><th>Status</th><th>Notes</th></tr>
    $summaryRows
  </table>

  $sectionsHtml

</body>
</html>
"@
}

Export-ModuleMember -Function `
    Get-DcHealthTestCatalog, Invoke-DcHealthTestById, New-DcHealthReportHtml
