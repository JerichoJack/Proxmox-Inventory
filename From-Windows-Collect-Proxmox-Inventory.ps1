[CmdletBinding()]
param(
    [string]$NodeConfig = "$PSScriptRoot\proxmox-nodes.json",
    [string]$OutFile = "$PSScriptRoot\proxmox-inventory.md",
    [string]$InventoryScript = "$PSScriptRoot\deploy-to-proxmox-node-for-inventory.sh",
    [switch]$AcceptHostKeys
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-Info($m){ Write-Host "[INFO] $m" -ForegroundColor Cyan }
function Write-Ok($m){ Write-Host "[OK]   $m" -ForegroundColor Green }
function Write-Warn($m){ Write-Host "[WARN] $m" -ForegroundColor Yellow }
function Write-Err($m){ Write-Host "[ERR]  $m" -ForegroundColor Red }

# Validate files
if (-not (Test-Path $NodeConfig)) { Write-Err "Node config not found: $NodeConfig"; exit 1 }
if (-not (Test-Path $InventoryScript)) { Write-Err "Inventory script not found: $InventoryScript"; exit 1 }
$nodes = Get-Content $NodeConfig | ConvertFrom-Json
if (-not $nodes) { Write-Err "No nodes parsed from $NodeConfig"; exit 1 }
Write-Ok "Collecting Inventory Data for $($nodes.Count) Proxmox Nodes..."

function Parse-ProxmoxInventory {
    param([string]$inventoryData, [string]$nodeName)
    
    $parsed = @{
        Node = $nodeName
        FQDN = 'unknown'
        Cluster = 'Standalone'
        PVE_Version = 'unknown'
        Uptime = 'unknown'
        IPs = @()
        Storage = @()
        StorageUsage = @()
        LXCs = @()
        VMs = @()
        CIFSIssues = $false
        CIFSStorageNames = @()
        Hardware = @{}
        NetworkIfaces = @()
    }
        # Parse Hardware Info
        if ($inventoryData -match '=== HARDWARE INFO ===(.+?)=== NETWORK ===') {
            $hwBlock = $matches[1]
            if ($hwBlock -match 'CPU Info:\s*(.+?)(?:\r?\n\r?\n|$)') { $parsed.Hardware.CPU = $matches[1].Trim() }
            if ($hwBlock -match 'Memory Info:\s*(.+?)(?:\r?\n\r?\n|$)') { $parsed.Hardware.Memory = $matches[1].Trim() }
            if ($hwBlock -match 'Disk Usage:\s*(.+?)(?:\r?\n\r?\n|$)') { $parsed.Hardware.Disk = $matches[1].Trim() }
            if ($hwBlock -match 'Load Average:\s*(.+?)(?:\r?\n|$)') { $parsed.Hardware.Load = $matches[1].Trim() }
            if ($hwBlock -match 'Temperature Sensors:(.+?)(?:\r?\n\r?\n|$)') { $parsed.Hardware.Temp = $matches[1].Trim() }
        }

        # Parse Network Interfaces and MACs
        if ($inventoryData -match 'Network Interfaces and MACs:(.+?)=== STORAGE CONFIGURATION ===') {
            $netBlock = $matches[1]
            $ifaceMatches = [regex]::Matches($netBlock, 'Interface: (\S+), MAC: (\S+)')
            foreach ($m in $ifaceMatches) {
                $parsed.NetworkIfaces += @{ Interface = $m.Groups[1].Value; MAC = $m.Groups[2].Value }
            }
        }

        # Parse Storage Usage (df -h)
        if ($inventoryData -match '=== STORAGE USAGE \(df -h\) ===(.+?)=== STORAGE CONFIGURATION ===') {
            $dfBlock = $matches[1]
            $dfLines = $dfBlock -split '\r?\n' | Where-Object { $_ -match '^/dev' }
            foreach ($line in $dfLines) { $parsed.StorageUsage += $line }
        }
    
    # Parse FQDN
    if ($inventoryData -match 'FQDN:\s*(.+)') {
        $parsed.FQDN = $matches[1].Trim()
    }
    
    # Parse cluster status
    if ($inventoryData -match 'Standalone \(not part of a cluster\)') {
        $parsed.Cluster = 'Standalone'
    } elseif ($inventoryData -match 'Cluster name:\s*(.+)') {
        $parsed.Cluster = $matches[1].Trim()
    }
    
    # Parse PVE version
    if ($inventoryData -match 'pve-manager[:/]\s*([\d\.]+)') {
        $parsed.PVE_Version = $matches[1]
    }
    
    # Parse uptime
    if ($inventoryData -match '=== UPTIME ===\s*\r?\n(.+?)(?:\r?\n|$)') {
        $parsed.Uptime = $matches[1].Trim() -replace '^up\s+', ''
    }
    
    # Parse IPs (look for lines starting with "IP: ")
    $ipMatches = [regex]::Matches($inventoryData, 'IP:\s+(\d+\.\d+\.\d+\.\d+)/\d+\s+(\S+)')
    foreach ($m in $ipMatches) {
        $ip = $m.Groups[1].Value
        if ($ip -ne '127.0.0.1') {
            $parsed.IPs += $ip
        }
    }
    
    # Parse storage status (using IndexOf for reliable extraction)
    $storageStartIdx = $inventoryData.IndexOf('=== STORAGE STATUS ===')
    $storageEndIdx = $inventoryData.IndexOf('=== CIFS', $storageStartIdx)
    if ($storageStartIdx -ge 0 -and $storageEndIdx -gt $storageStartIdx) {
        $storageBlock = $inventoryData.Substring($storageStartIdx, $storageEndIdx - $storageStartIdx)
        $storageLines = $storageBlock -split '\r?\n' | Where-Object { 
            $_ -match '^\S+\s+(dir|zfspool|lvmthin|pbs|cifs|nfs)\s+(active|inactive)' 
        }
        
        foreach ($line in $storageLines) {
            if ($line -match '^(\S+)\s+(\S+)\s+(\S+)') {
                $storageName = $matches[1]
                $storageType = $matches[2]
                $storageStatus = $matches[3]
                $parsed.Storage += "$storageName ($storageType): $storageStatus"
            }
        }
    }
    
    # Parse CIFS storage names from storage.cfg
    if ($inventoryData -match '=== STORAGE CONFIGURATION ===') {
        $cifsMatches = [regex]::Matches($inventoryData, 'cifs:\s+(\S+)')
        foreach ($m in $cifsMatches) {
            $parsed.CIFSStorageNames += $m.Groups[1].Value
        }
    }
    
    # Check for CIFS issues
    $parsed.CIFSIssues = $inventoryData -match 'DETECTED:\s*NT_STATUS_ACCESS_DENIED'
    
    # Parse LXC containers (using IndexOf for reliable extraction)
    $lxcStartIdx = $inventoryData.IndexOf('=== LXC CONTAINERS ===')
    $lxcEndIdx = $inventoryData.IndexOf('=== LXC CONFIGURATIONS ===', $lxcStartIdx)
    if ($lxcStartIdx -ge 0 -and $lxcEndIdx -gt $lxcStartIdx) {
        $lxcBlock = $inventoryData.Substring($lxcStartIdx, $lxcEndIdx - $lxcStartIdx)
        $lxcLines = $lxcBlock -split '\r?\n' | Where-Object { $_ -match '^\s*\d+' -and $_ -notmatch '^VMID' }
        foreach ($line in $lxcLines) {
            # Try to extract Name from the line, fallback to Hostname if empty
            if ($line -match '^\s*(\d+)\s+(\S+)\s+(\S*)\s+(.+)$') {
                $lxcId = $matches[1]
                $status = $matches[2]
                $name = $matches[3].Trim()
                $hostname = $matches[4].Trim()
                if (-not $name -or $name -eq '-') { $name = $hostname }
                $parsed.LXCs += @{
                    ID = $lxcId
                    Status = $status
                    Name = $name
                    Hostname = $hostname
                    IP = '-'
                    Cores = '-'
                    Memory = '-'
                }
            }
        }
    }
    
    # Parse LXC configs for additional details (using IndexOf for each LXC)
    $lxcConfigStartIdx = $inventoryData.IndexOf('=== LXC CONFIGURATIONS ===')
    if ($lxcConfigStartIdx -ge 0) {
        foreach ($lxc in $parsed.LXCs) {
            $lxcMarker = "--- LXC $($lxc.ID) ---"
            $lxcIdx = $inventoryData.IndexOf($lxcMarker, $lxcConfigStartIdx)
            if ($lxcIdx -ge 0) {
                # Find next LXC marker or end marker
                $nextLxcIdx = $inventoryData.IndexOf('--- LXC ', $lxcIdx + $lxcMarker.Length)
                $nextVmIdx = $inventoryData.IndexOf('--- VM ', $lxcIdx + $lxcMarker.Length)
                $nextSectionIdx = $inventoryData.IndexOf('===', $lxcIdx + $lxcMarker.Length)
                
                # Use the earliest next marker as end point
                $endIdx = $nextLxcIdx
                if (($nextVmIdx -gt 0) -and (($endIdx -lt 0) -or ($nextVmIdx -lt $endIdx))) { $endIdx = $nextVmIdx }
                if (($nextSectionIdx -gt 0) -and (($endIdx -lt 0) -or ($nextSectionIdx -lt $endIdx))) { $endIdx = $nextSectionIdx }
                if ($endIdx -lt 0) { $endIdx = $inventoryData.Length }
                
                $config = $inventoryData.Substring($lxcIdx, $endIdx - $lxcIdx)
                
                # Parse hostname
                if ($config -match 'hostname:\s*(\S+)') {
                    $lxc.Hostname = $matches[1]
                }
                
                # Parse cores
                if ($config -match 'cores:\s*(\d+)') {
                    $lxc.Cores = $matches[1]
                } else {
                    $lxc.Cores = '1'
                }
                
                # Parse memory
                if ($config -match 'memory:\s*(\d+)') {
                    $mem = $matches[1]
                    $lxc.Memory = "$mem MB"
                }
                
                # Parse IP from tags
                if ($config -match 'tags:.*?(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})') {
                    $lxc.IP = $matches[1]
                }
            }
        }
    }
    
    # Parse VMs (using IndexOf for reliable extraction)
    $vmStartIdx = $inventoryData.IndexOf('=== VM CONFIGURATIONS ===')
    $vmEndIdx = $inventoryData.IndexOf('=== LEGACY SMB CREDENTIALS ===', $vmStartIdx)
    if ($vmStartIdx -ge 0 -and $vmEndIdx -gt $vmStartIdx) {
        $vmBlock = $inventoryData.Substring($vmStartIdx, $vmEndIdx - $vmStartIdx)
        $vmMarkers = [regex]::Matches($vmBlock, '--- VM (\d+) ---')
        for ($i = 0; $i -lt $vmMarkers.Count; $i++) {
            $vmId = $vmMarkers[$i].Groups[1].Value
            $startIdx = $vmMarkers[$i].Index
            $endIdx = ($i+1 -lt $vmMarkers.Count) ? $vmMarkers[$i+1].Index : $vmBlock.Length
            $vmSection = $vmBlock.Substring($startIdx, $endIdx - $startIdx)
            $vm = @{ ID = $vmId; Name = '-'; Status = '-'; CPU = '-'; RAM = '-'; Disk = '-'; Network = '-'; OSType = '-' }
            if ($vmSection -match 'name:\s*(\S+)') { $vm.Name = $matches[1] }
            if ($vmSection -match 'VM Status:\s*([\s\S]+?)VM Resource Usage:') { $vm.Status = ($matches[1] -split '\r?\n')[0].Trim() }
            if ($vmSection -match 'VM Hardware Info:[\s\S]+?smp (\d+)') { $vm.CPU = $matches[1] }
            if ($vmSection -match 'memory:\s*(\d+)') { $vm.RAM = "$($matches[1]) MB" }
            if ($vmSection -match 'scsi0:\s*(\S+)') { $vm.Disk = $matches[1] }
            if ($vmSection -match 'VM Network Info:[\s\S]+?"name":\s*"([^"]+)"') { $vm.Network = $matches[1] }
            if ($vmSection -match 'VM OS Type:[\s\S]+?"name":\s*"([^"]+)"') { $vm.OSType = $matches[1] }
            $parsed.VMs += $vm
        }
    }
    
    return $parsed
}

$inventoryBlocks = @()

foreach ($n in $nodes) {
    Write-Info "Collecting from $($n.name) ($($n.ip))"
    $sshUser = $n.user
    $sshHost = $n.ip
    $pw = $n.password

    $nodeSummary = @()
    try {
        # Run the inventory script as a separate command
        Write-Info "  Executing inventory collection on $($n.name)..."
        $remoteOutput = & plink -ssh -batch -pw $pw "${sshUser}@${sshHost}" "/tmp/proxmox-inventory.sh; echo EXITCODE:$?" 2>&1
        # Suppress remote file and exit code messages
        $remoteOutputFiltered = $remoteOutput | Where-Object { ($_ -notmatch '^/tmp/proxmox-inventory-.+\.txt$') -and ($_ -notmatch '^EXITCODE:') }
        Write-Info "Remote command output for $($n.name):"
        $remoteOutputFiltered | ForEach-Object { Write-Host $_ }
        # Improved remote output and exit code parsing
        $remoteFile = ($remoteOutput | Where-Object { $_ -match '^/tmp/proxmox-inventory-.+\.txt$' } | Select-Object -Last 1)
        $exitCodeLine = ($remoteOutput | Where-Object { $_ -match '^EXITCODE:' } | Select-Object -Last 1)
        $exitCode = $null
        if ($exitCodeLine) {
            if ($exitCodeLine -match '^EXITCODE:(\d+)$') {
                $exitCode = $matches[1]
            } elseif ($exitCodeLine -match '^EXITCODE:(True|False)$') {
                $exitCode = $matches[1]
            }
        }
        # Only show exit code if not suppressed
        # if ($exitCode) {
        #     Write-Info "Remote command exit code for $($n.name): $exitCode"
        # } else {
        #     Write-Warn "Could not determine remote command exit code for $($n.name)."
        # }
        if (-not $remoteOutput -or $remoteOutput.Count -eq 0) {
            Write-Err "Remote command did not return any output for $($n.name). Possible SSH or shell issue. Skipping node."
            $nodeSummary += "## Node: $($n.name) ($($n.ip))"
            $nodeSummary += ""
            $nodeSummary += "**ERROR:** Remote command did not return any output. Possible SSH or shell issue. Node skipped."
            $inventoryBlocks += ($nodeSummary -join "`n")
            $inventoryBlocks += "---"
            continue
        }
        if ($remoteOutput -match 'cannot execute: required file not found') {
            Write-Err "Remote script not found or not executable on $($n.name). Check upload and permissions."
            $nodeSummary += "## Node: $($n.name) ($($n.ip))"
            $nodeSummary += ""
            $nodeSummary += "**ERROR:** Remote script not found or not executable. Node skipped."
            $inventoryBlocks += ($nodeSummary -join "`n")
            $inventoryBlocks += "---"
            continue
        }
        if ($remoteFile) {
            Write-Info "  Retrieving inventory from $remoteFile..."
            # Download the inventory file
            $localTempFile = [System.IO.Path]::GetTempFileName()
            if ($AcceptHostKeys) {
                Write-Warn "If this is the first connection to $($n.name), you may need to manually accept the host key when prompted."
                & pscp -pw $pw "${sshUser}@${sshHost}:$remoteFile" "$localTempFile" 2>&1 | Out-Null
            } else {
                & pscp -batch -pw $pw "${sshUser}@${sshHost}:$remoteFile" "$localTempFile" 2>&1 | Out-Null
            }
            # Read and parse the inventory
            $inventoryData = Get-Content $localTempFile -Raw
            $parsed = Parse-ProxmoxInventory -inventoryData $inventoryData -nodeName $n.name
            # Clean up temp file
            Remove-Item $localTempFile -Force
            # Generate structured summary
            $nodeSummary += "## Node: $($n.name) ($($n.ip))"
            $nodeSummary += ""
            $nodeSummary += "| Attribute | Value |"
            $nodeSummary += "|-----------|-------|"
            $nodeSummary += "| FQDN | $($parsed.FQDN) |"
            $nodeSummary += "| PVE Version | $($parsed.PVE_Version) |"
            $nodeSummary += "| Cluster | $($parsed.Cluster) |"
            $nodeSummary += "| Uptime | $($parsed.Uptime) |"
            $nodeSummary += "| IP Addresses | $($parsed.IPs -join ', ') |"
            $nodeSummary += ""
            if ($parsed.Hardware.Count -gt 0) {
                $nodeSummary += "### Hardware Info"
                $nodeSummary += ""
                foreach ($k in $parsed.Hardware.Keys) {
                    $nodeSummary += "- $($k): $($parsed.Hardware[$k])"
                }
                $nodeSummary += ""
            }
            if ($parsed.NetworkIfaces.Count -gt 0) {
                $nodeSummary += "### Network Interfaces"
                $nodeSummary += ""
                $nodeSummary += "| Interface | MAC Address |"
                $nodeSummary += "|-----------|-------------|"
                foreach ($iface in $parsed.NetworkIfaces) {
                    $nodeSummary += "| $($iface.Interface) | $($iface.MAC) |"
                }
                $nodeSummary += ""
            }
            if ($parsed.StorageUsage.Count -gt 0) {
                $nodeSummary += "### Storage Usage (df -h)"
                $nodeSummary += ""
                foreach ($line in $parsed.StorageUsage) {
                    $nodeSummary += "- $line"
                }
                $nodeSummary += ""
            }
            if ($parsed.Storage.Count -gt 0) {
                $nodeSummary += "### Storage"
                $nodeSummary += ""
                foreach ($s in $parsed.Storage) {
                    $nodeSummary += "- $s"
                }
                $nodeSummary += ""
            }
            if ($parsed.LXCs.Count -gt 0) {
                $nodeSummary += "### LXC Containers ($($parsed.LXCs.Count))"
                $nodeSummary += ""
                $nodeSummary += "| ID | Name | Status | Hostname | IP | Cores | Memory |"
                $nodeSummary += "|----|------|--------|----------|----|----|--------|"
                foreach ($lxc in $parsed.LXCs) {
                    $nodeSummary += "| $($lxc.ID) | $($lxc.Name) | $($lxc.Status) | $($lxc.Hostname) | $($lxc.IP) | $($lxc.Cores) | $($lxc.Memory) |"
                }
                $nodeSummary += ""
            }
            if ($parsed.VMs.Count -gt 0) {
                $nodeSummary += "### Virtual Machines ($($parsed.VMs.Count))"
                $nodeSummary += ""
                $nodeSummary += "| ID | Name | Status | CPU | RAM | Disk | Network | OS Type |"
                $nodeSummary += "|----|------|--------|-----|-----|------|---------|---------|"
                foreach ($vm in $parsed.VMs) {
                    $nodeSummary += "| $($vm.ID) | $($vm.Name) | $($vm.Status) | $($vm.CPU) | $($vm.RAM) | $($vm.Disk) | $($vm.Network) | $($vm.OSType) |"
                }
                $nodeSummary += ""
            }
            if ($parsed.CIFSIssues) {
                $nodeSummary += "### ⚠️ CIFS Authentication Issues Detected"
                $nodeSummary += ""
                $nodeSummary += "**Status**: `NT_STATUS_ACCESS_DENIED` on CIFS storage"
                $nodeSummary += ""
                if ($parsed.CIFSStorageNames.Count -gt 0) {
                    $nodeSummary += "**Affected CIFS Storage:** " + ($parsed.CIFSStorageNames -join ', ')
                }
                $nodeSummary += ""
            }
            $inventoryBlocks += ($nodeSummary -join "`n")
            $inventoryBlocks += "---"
            Write-Ok "Inventory collected for $($n.name)"
        } else {
            Write-Warn "Could not determine remote inventory file path for $($n.name)"
            $nodeSummary += "## Node: $($n.name) ($($n.ip))"
            $nodeSummary += ""
            $nodeSummary += "**ERROR:** Could not determine remote inventory file path. Node skipped."
            $inventoryBlocks += ($nodeSummary -join "`n")
            $inventoryBlocks += "---"
        }
    } catch {
        Write-Err "Failed to collect from $($n.name): $($_.Exception.Message)"
        $nodeSummary += "## Node: $($n.name) ($($n.ip))"
        $nodeSummary += ""
        $nodeSummary += "**ERROR:** $($_.Exception.Message)"
        $inventoryBlocks += ($nodeSummary -join "`n")
        $inventoryBlocks += "---"
    }
}

# Write output file after all nodes are processed
if ($inventoryBlocks.Count -gt 0) {
    $header = @(
        "# Proxmox Infrastructure Inventory",
        "",
        "Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
        "",
        "---",
        "",
        "## Executive Summary",
        "",
        "**Total Nodes**: $($nodes.Count)",
        "**Nodes with CIFS Issues**: $($inventoryBlocks | Select-String 'CIFS Authentication Issues Detected' | Measure-Object | ForEach-Object { $_.Count })",
        "",
        "---",
        ""
    )
    Set-Content -Path $OutFile -Value ($header + $inventoryBlocks) -Encoding UTF8
}
Write-Ok "Inventory collection complete. Output written to $OutFile"