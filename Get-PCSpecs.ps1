<#
.SYNOPSIS
    Thu thập đầy đủ cấu hình phần cứng & hệ thống Windows trực tiếp từ OS (không cần vào BIOS/CMOS).
.DESCRIPTION
    Tương thích Windows PowerShell 5.1 & PowerShell 7+ (Windows 10/11, cả bản 24H2+ đã bỏ wmic).
    Chỉ đọc thông tin (read-only), không thay đổi hệ thống.
    Xuất kết quả ra màn hình console và lưu tự động thành 2 file: .txt và .json.
.PARAMETER OutputDir
    Thư mục lưu file báo cáo. Mặc định là thư mục chứa script (fallback Desktop / Temp nếu chỉ đọc).
.PARAMETER NoPause
    Không dừng chờ bấm phím khi kết thúc (tiện khi chạy tự động / hàng loạt).
.PARAMETER NoJson
    Chỉ lưu file .txt, không lưu file .json.
.PARAMETER NoTxt
    Chỉ lưu file .json, không lưu file .txt.
#>
[CmdletBinding()]
param(
    [string]$OutputDir = "",
    [switch]$NoPause,
    [switch]$NoJson,
    [switch]$NoTxt
)

$ErrorActionPreference = 'SilentlyContinue'
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch {}

# Xác định quyền Administrator
$IsAdmin = $false
try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    $IsAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch {}

# Xác định thư mục xuất file
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $OutputDir = $PSScriptRoot
    } elseif (-not [string]::IsNullOrWhiteSpace($MyInvocation.MyCommand.Path)) {
        $OutputDir = Split-Path -Parent $MyInvocation.MyCommand.Path
    } else {
        $OutputDir = [Environment]::GetFolderPath('Desktop')
    }
}

#region Helper Functions
function Invoke-SafeCim {
    param(
        [Parameter(Mandatory = $true)][string]$ClassName,
        [string]$Namespace = 'root\cimv2',
        [string]$Filter = ''
    )
    try {
        if ([string]::IsNullOrWhiteSpace($Filter)) {
            $res = Get-CimInstance -Namespace $Namespace -ClassName $ClassName -ErrorAction Stop
        } else {
            $res = Get-CimInstance -Namespace $Namespace -ClassName $ClassName -Filter $Filter -ErrorAction Stop
        }
        if ($null -eq $res) { return @() }
        return @($res)
    } catch {
        return @()
    }
}

function Format-Bytes {
    param([double]$Bytes)
    if ($Bytes -le 0) { return 'N/A' }
    $units = @('B', 'KB', 'MB', 'GB', 'TB', 'PB')
    $idx = 0
    $val = $Bytes
    while ($val -ge 1024 -and $idx -lt ($units.Count - 1)) {
        $val = $val / 1024.0
        $idx++
    }
    return ('{0:N2} {1}' -f $val, $units[$idx])
}

function Format-DecimalGB {
    param([double]$Bytes)
    if ($Bytes -le 0) { return 'N/A' }
    $gb = $Bytes / 1000000000.0
    if ($gb -ge 1000) {
        return ('{0:N2} TB ({1:N0} GB)' -f ($gb / 1000.0), $gb)
    }
    return ('{0:N1} GB' -f $gb)
}

function Get-TextOrNA {
    param($Value)
    if ($null -eq $Value) { return 'N/A' }
    $s = (([string]$Value).Trim() -replace '\s+', ' ')
    if ([string]::IsNullOrWhiteSpace($s)) { return 'N/A' }
    return $s
}

function Decode-WmiString {
    param($CharArray)
    if ($null -eq $CharArray) { return $null }
    $chars = New-Object System.Collections.Generic.List[char]
    foreach ($code in $CharArray) {
        if ($code -eq 0) { break }
        $chars.Add([char][int]$code)
    }
    $s = (-join $chars.ToArray()).Trim()
    if ([string]::IsNullOrWhiteSpace($s)) { return $null }
    return $s
}

function Convert-RegBytesToUInt64 {
    param($Value)
    if ($null -eq $Value) { return [uint64]0 }
    try {
        if ($Value -is [byte[]]) {
            if ($Value.Length -ge 8) {
                return [BitConverter]::ToUInt64($Value, 0)
            } elseif ($Value.Length -ge 4) {
                return [uint64][BitConverter]::ToUInt32($Value, 0)
            } else {
                return [uint64]0
            }
        }
        if ($Value -is [int64]) {
            if ($Value -lt 0) {
                return [BitConverter]::ToUInt64([BitConverter]::GetBytes($Value), 0)
            }
            return [uint64]$Value
        }
        if ($Value -is [int32]) {
            if ($Value -lt 0) {
                return [uint64][BitConverter]::ToUInt32([BitConverter]::GetBytes($Value), 0)
            }
            return [uint64]$Value
        }
        return [uint64]$Value
    } catch {
        return [uint64]0
    }
}

function Get-MemoryTypeName {
    param([int]$SmbiosType, [int]$LegacyType)
    $map = @{
        20 = 'DDR'
        21 = 'DDR2'
        22 = 'DDR2 FB-DIMM'
        24 = 'DDR3'
        26 = 'DDR4'
        27 = 'LPDDR'
        28 = 'LPDDR2'
        29 = 'LPDDR3'
        30 = 'LPDDR4'
        34 = 'DDR5'
        35 = 'LPDDR5'
    }
    if ($map.ContainsKey($SmbiosType)) { return $map[$SmbiosType] }
    if ($map.ContainsKey($LegacyType)) { return $map[$LegacyType] }
    if ($SmbiosType -gt 0) { return "Unknown (SMBIOS $SmbiosType)" }
    return 'Unknown'
}

function Get-FormFactorName {
    param([int]$Code)
    $map = @{
        0  = 'Unknown'
        8  = 'DIMM'
        12 = 'SODIMM'
        13 = 'SRIMM'
        14 = 'FB-DIMM'
    }
    if ($map.ContainsKey($Code)) { return $map[$Code] }
    if ($Code -gt 0) { return "Code $Code" }
    return 'Unknown'
}

function Get-ChassisTypeName {
    param([int]$PCSystemType)
    $map = @{
        0 = 'Unspecified'
        1 = 'Desktop'
        2 = 'Laptop / Mobile'
        3 = 'Workstation'
        4 = 'Enterprise Server'
        5 = 'SOHO Server'
        6 = 'Appliance PC'
        7 = 'Performance Server'
        8 = 'Slate / Tablet'
    }
    if ($map.ContainsKey($PCSystemType)) { return $map[$PCSystemType] }
    return "Type $PCSystemType"
}

function Get-LicenseStatusName {
    param([int]$Status)
    $map = @{
        0 = 'Chưa kích hoạt (Unlicensed)'
        1 = 'Đã kích hoạt (Licensed)'
        2 = 'Ân hạn OOB (OOBGrace)'
        3 = 'Ân hạn OOT (OOTGrace)'
        4 = 'Không hợp lệ (NonGenuineGrace)'
        5 = 'Cần thông báo (Notification)'
        6 = 'Gia hạn mở rộng (ExtendedGrace)'
    }
    if ($map.ContainsKey($Status)) { return $map[$Status] }
    return "Status $Status"
}

function Get-DiskBusTypeName {
    param($Code)
    $map = @{
        0  = 'Unknown'
        1  = 'SCSI'
        2  = 'ATAPI'
        3  = 'ATA'
        4  = '1394'
        5  = 'SSA'
        6  = 'Fibre Channel'
        7  = 'USB'
        8  = 'RAID'
        9  = 'iSCSI'
        10 = 'SAS'
        11 = 'SATA'
        12 = 'SD'
        13 = 'MMC'
        14 = 'Virtual'
        15 = 'File Backed Virtual'
        16 = 'Spaces'
        17 = 'NVMe'
        18 = 'SCM'
        19 = 'UFS'
    }
    $s = [string]$Code
    if ($s -match '^\d+$') {
        $i = [int]$s
        if ($map.ContainsKey($i)) { return $map[$i] }
    }
    if (-not [string]::IsNullOrWhiteSpace($s)) { return $s }
    return 'Unknown'
}

function Get-DiskMediaTypeName {
    param($Code)
    $s = [string]$Code
    switch ($s) {
        '0' { return 'Unspecified' }
        '3' { return 'HDD' }
        '4' { return 'SSD' }
        '5' { return 'SCM' }
        default {
            if (-not [string]::IsNullOrWhiteSpace($s)) { return $s }
            return 'Unspecified'
        }
    }
}

$Lines = New-Object System.Collections.Generic.List[string]

function Write-Banner {
    param([string]$Text)
    $bar = '=' * 72
    $Lines.Add($bar)
    $Lines.Add("  $Text")
    $Lines.Add($bar)
    Write-Host $bar -ForegroundColor Cyan
    Write-Host "  $Text" -ForegroundColor White
    Write-Host $bar -ForegroundColor Cyan
}

function Write-Section {
    param([string]$Title)
    $line = "--- $Title " + ('-' * [Math]::Max(4, 67 - $Title.Length))
    $Lines.Add('')
    $Lines.Add($line)
    Write-Host ''
    Write-Host $line -ForegroundColor Yellow
}

function Write-Field {
    param([string]$Label, [string]$Value)
    $formatted = '  {0,-28}: {1}' -f $Label, $Value
    $Lines.Add($formatted)
    Write-Host ('  {0,-28}: ' -f $Label) -NoNewline -ForegroundColor Gray
    Write-Host $Value -ForegroundColor White
}

function Write-Note {
    param([string]$Text)
    $formatted = "  $Text"
    $Lines.Add($formatted)
    Write-Host $formatted -ForegroundColor DarkGray
}
#endregion

$ScanTime = Get-Date
Write-Host 'Đang thu thập cấu hình máy tính, vui lòng đợi vài giây...' -ForegroundColor Green

# 1. SYSTEM & OS
$cs = (Invoke-SafeCim -ClassName 'Win32_ComputerSystem') | Select-Object -First 1
$os = (Invoke-SafeCim -ClassName 'Win32_OperatingSystem') | Select-Object -First 1
$cvReg = $null
try {
    $cvReg = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
} catch {}

$osDisplayVer = if ($cvReg -and $cvReg.DisplayVersion) { $cvReg.DisplayVersion } elseif ($cvReg -and $cvReg.ReleaseId) { $cvReg.ReleaseId } else { 'N/A' }
$osBuild = if ($os) { $os.BuildNumber } elseif ($cvReg) { $cvReg.CurrentBuild } else { 'N/A' }
$osUbr = if ($cvReg -and ($null -ne $cvReg.UBR)) { ".$($cvReg.UBR)" } else { '' }
$osInstallStr = if ($os -and $os.InstallDate) { $os.InstallDate.ToString('yyyy-MM-dd HH:mm:ss') } else { 'N/A' }
$lastBootStr = 'N/A'
$uptimeStr = 'N/A'
if ($os -and $os.LastBootUpTime) {
    $lastBootStr = $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm:ss')
    $up = $ScanTime - $os.LastBootUpTime
    $uptimeStr = '{0} ngày {1} giờ {2} phút' -f [int]$up.TotalDays, $up.Hours, $up.Minutes
}

$licenseStatus = 'N/A'
$licList = Invoke-SafeCim -ClassName 'SoftwareLicensingProduct' -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL"
if ($licList.Count -gt 0) {
    $licenseStatus = Get-LicenseStatusName ([int]$licList[0].LicenseStatus)
}

$pcType = if ($cs -and ($null -ne $cs.PCSystemType)) { Get-ChassisTypeName ([int]$cs.PCSystemType) } else { 'N/A' }

$systemInfo = [ordered]@{
    ComputerName = Get-TextOrNA $env:COMPUTERNAME
    UserName     = Get-TextOrNA $env:USERNAME
    Domain       = if ($cs) { Get-TextOrNA $cs.Domain } else { 'N/A' }
    Manufacturer = if ($cs) { Get-TextOrNA $cs.Manufacturer } else { 'N/A' }
    Model        = if ($cs) { Get-TextOrNA $cs.Model } else { 'N/A' }
    PCSystemType = $pcType
    OSName       = if ($os) { Get-TextOrNA $os.Caption } else { 'N/A' }
    OSVersion    = $osDisplayVer
    OSBuild      = "$osBuild$osUbr"
    Architecture = if ($os) { Get-TextOrNA $os.OSArchitecture } else { 'N/A' }
    InstallDate  = $osInstallStr
    LastBootTime = $lastBootStr
    Uptime       = $uptimeStr
    License      = $licenseStatus
    IsAdmin      = $IsAdmin
}

# 2. MAINBOARD / BIOS / UEFI / SECURE BOOT / TPM (khong can vao BIOS/CMOS)
$board = (Invoke-SafeCim -ClassName 'Win32_BaseBoard') | Select-Object -First 1
$bios = (Invoke-SafeCim -ClassName 'Win32_BIOS') | Select-Object -First 1

$biosRelease = 'N/A'
if ($bios -and $bios.ReleaseDate) {
    try { $biosRelease = $bios.ReleaseDate.ToString('yyyy-MM-dd') } catch { $biosRelease = Get-TextOrNA $bios.ReleaseDate }
}
$smbiosVer = 'N/A'
if ($bios -and ($null -ne $bios.SMBIOSMajorVersion)) {
    $smbiosVer = "$($bios.SMBIOSMajorVersion).$($bios.SMBIOSMinorVersion)"
}

# Xác định UEFI / Legacy không cần vào BIOS (ưu tiên Win32 API GetFirmwareType - không cần Admin)
$bootMode = 'Unknown'
try {
    if (-not ('WinPcSpecs.FirmwareHelper' -as [type])) {
        Add-Type -Namespace 'WinPcSpecs' -Name 'FirmwareHelper' -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
public static extern bool GetFirmwareType(out uint firmwareType);
'@ -ErrorAction Stop
    }
    [uint32]$fwType = 0
    if ([WinPcSpecs.FirmwareHelper]::GetFirmwareType([ref]$fwType)) {
        switch ($fwType) {
            1 { $bootMode = 'Legacy BIOS' }
            2 { $bootMode = 'UEFI' }
        }
    }
} catch {}

if ($bootMode -eq 'Unknown' -and -not [string]::IsNullOrWhiteSpace($env:firmware_type)) {
    $bootMode = $env:firmware_type.ToUpper()
}
if ($bootMode -eq 'Unknown') {
    try {
        $ctrlReg = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name 'PEFirmwareType' -ErrorAction Stop
        if ($ctrlReg.PEFirmwareType -eq 2) { $bootMode = 'UEFI' }
        elseif ($ctrlReg.PEFirmwareType -eq 1) { $bootMode = 'Legacy BIOS' }
    } catch {}
}
if ($bootMode -eq 'Unknown') {
    if (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State') {
        $bootMode = 'UEFI'
    }
}

# Xác định Secure Boot
$secureBoot = 'N/A'
try {
    $sb = Confirm-SecureBootUEFI -ErrorAction Stop
    if ($sb) { $secureBoot = 'Bật (Enabled)' } else { $secureBoot = 'Tắt (Disabled)' }
    if ($bootMode -eq 'Unknown') { $bootMode = 'UEFI' }
} catch {
    $errMsg = $_.Exception.Message
    if ($errMsg -match 'not supported|PlatformNotSupported|Cmdlet not supported') {
        $secureBoot = 'Không hỗ trợ (Legacy / không phải UEFI)'
        if ($bootMode -eq 'Unknown') { $bootMode = 'Legacy BIOS' }
    } else {
        try {
            $sbReg = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -Name 'UEFISecureBootEnabled' -ErrorAction Stop
            if ($sbReg.UEFISecureBootEnabled -eq 1) { $secureBoot = 'Bật (Enabled)' }
            elseif ($sbReg.UEFISecureBootEnabled -eq 0) { $secureBoot = 'Tắt (Disabled)' }
        } catch {
            $secureBoot = if (-not $IsAdmin) { 'Cần quyền Admin (không đọc được)' } else { 'N/A' }
        }
    }
}

# Xác định TPM
$tpmInfo = [ordered]@{
    Status  = if ($IsAdmin) { 'Không phát hiện' } else { 'Cần chạy với quyền Admin để kiểm tra' }
    Version = 'N/A'
    Enabled = 'N/A'
    Ready   = 'N/A'
}
$tpmCim = (Invoke-SafeCim -Namespace 'root\cimv2\security\microsofttpm' -ClassName 'Win32_Tpm') | Select-Object -First 1
if ($tpmCim) {
    $tpmInfo.Status = 'Có TPM'
    $tpmInfo.Version = Get-TextOrNA $tpmCim.SpecVersion
    $tpmInfo.Enabled = [string]$tpmCim.IsEnabled_InitialValue
    $tpmInfo.Ready = [string]$tpmCim.IsActivated_InitialValue
} else {
    try {
        $tpmCmd = Get-Tpm -ErrorAction Stop
        if ($tpmCmd -and $tpmCmd.TpmPresent) {
            $tpmInfo.Status = 'Có TPM'
            $tpmInfo.Enabled = [string]$tpmCmd.TpmEnabled
            $tpmInfo.Ready = [string]$tpmCmd.TpmReady
            $tpmInfo.Version = if ($tpmCmd.ManufacturerVersionFull20) { Get-TextOrNA $tpmCmd.ManufacturerVersionFull20 } else { Get-TextOrNA $tpmCmd.ManufacturerVersion }
        } elseif ($tpmCmd -and (-not $tpmCmd.TpmPresent)) {
            $tpmInfo.Status = 'Không có / đang tắt trong BIOS'
        }
    } catch {}
}

$firmwareInfo = [ordered]@{
    BoardManufacturer = if ($board) { Get-TextOrNA $board.Manufacturer } else { 'N/A' }
    BoardProduct      = if ($board) { Get-TextOrNA $board.Product } else { 'N/A' }
    BoardVersion      = if ($board) { Get-TextOrNA $board.Version } else { 'N/A' }
    BoardSerial       = if ($board) { Get-TextOrNA $board.SerialNumber } else { 'N/A' }
    BiosManufacturer  = if ($bios) { Get-TextOrNA $bios.Manufacturer } else { 'N/A' }
    BiosVersion       = if ($bios) { Get-TextOrNA $bios.SMBIOSBIOSVersion } else { 'N/A' }
    BiosReleaseDate   = $biosRelease
    SystemSerial      = if ($bios) { Get-TextOrNA $bios.SerialNumber } else { 'N/A' }
    SMBIOSVersion     = $smbiosVer
    BootMode          = $bootMode
    SecureBoot        = $secureBoot
    TPM               = $tpmInfo
}

# 3. CPU
$cpusRaw = Invoke-SafeCim -ClassName 'Win32_Processor'
$hypervisorPresent = $false
if ($cs -and $cs.HypervisorPresent) { $hypervisorPresent = $true }
$cpuList = @()
foreach ($c in $cpusRaw) {
    $virtStr = 'N/A'
    if ($hypervisorPresent) {
        $virtStr = 'Đã bật (đang được Hypervisor sử dụng)'
    } elseif ($null -ne $c.VirtualizationFirmwareEnabled) {
        if ($c.VirtualizationFirmwareEnabled) { $virtStr = 'Bật (Enabled)' } else { $virtStr = 'Tắt (Disabled)' }
    }
    $cpuList += [ordered]@{
        Name           = Get-TextOrNA $c.Name
        Manufacturer   = Get-TextOrNA $c.Manufacturer
        Socket         = Get-TextOrNA $c.SocketDesignation
        Cores          = $c.NumberOfCores
        Threads        = $c.NumberOfLogicalProcessors
        BaseMaxMHz     = $c.MaxClockSpeed
        CurrentMHz     = $c.CurrentClockSpeed
        L2CacheKB      = $c.L2CacheSize
        L3CacheKB      = $c.L3CacheSize
        Virtualization = $virtStr
        SLAT           = if ($null -ne $c.SecondLevelAddressTranslationExtensions) { [string]$c.SecondLevelAddressTranslationExtensions } else { 'N/A' }
        ProcessorId    = Get-TextOrNA $c.ProcessorId
    }
}

# 4. RAM
$memArray = (Invoke-SafeCim -ClassName 'Win32_PhysicalMemoryArray') | Where-Object { $_.Use -eq 3 -or $null -eq $_.Use } | Select-Object -First 1
if (-not $memArray) { $memArray = (Invoke-SafeCim -ClassName 'Win32_PhysicalMemoryArray') | Select-Object -First 1 }
$memSticksRaw = Invoke-SafeCim -ClassName 'Win32_PhysicalMemory'

$totalSlots = if ($memArray -and $memArray.MemoryDevices) { [int]$memArray.MemoryDevices } else { 0 }
$maxCapBytes = [double]0
if ($memArray) {
    if ($memArray.MaxCapacityEx -and $memArray.MaxCapacityEx -gt 0) {
        $maxCapBytes = [double]$memArray.MaxCapacityEx * 1024.0
    } elseif ($memArray.MaxCapacity -and $memArray.MaxCapacity -gt 0) {
        $maxCapBytes = [double]$memArray.MaxCapacity * 1024.0
    }
}

$installedBytes = [double]0
$ramSticks = @()
foreach ($m in $memSticksRaw) {
    $cap = [double]$m.Capacity
    $installedBytes += $cap
    $smbiosType = if ($null -ne $m.SMBIOSMemoryType) { [int]$m.SMBIOSMemoryType } else { 0 }
    $legacyType = if ($null -ne $m.MemoryType) { [int]$m.MemoryType } else { 0 }
    $formCode = if ($null -ne $m.FormFactor) { [int]$m.FormFactor } else { 0 }
    $ramSticks += [ordered]@{
        Slot                 = Get-TextOrNA $m.DeviceLocator
        Bank                 = Get-TextOrNA $m.BankLabel
        CapacityBytes        = [uint64]$cap
        Capacity             = Format-Bytes $cap
        Type                 = Get-MemoryTypeName -SmbiosType $smbiosType -LegacyType $legacyType
        FormFactor           = Get-FormFactorName $formCode
        SpeedMHz             = $m.Speed
        ConfiguredClockSpeed = $m.ConfiguredClockSpeed
        Manufacturer         = Get-TextOrNA $m.Manufacturer
        PartNumber           = Get-TextOrNA $m.PartNumber
        SerialNumber         = Get-TextOrNA $m.SerialNumber
    }
}

$usableBytes = if ($os -and $os.TotalVisibleMemorySize) { [double]$os.TotalVisibleMemorySize * 1024.0 } else { 0 }
$freeBytes = if ($os -and $os.FreePhysicalMemory) { [double]$os.FreePhysicalMemory * 1024.0 } else { 0 }

$ramInfo = [ordered]@{
    InstalledBytes = [uint64]$installedBytes
    Installed      = Format-Bytes $installedBytes
    UsableByOS     = Format-Bytes $usableBytes
    FreeNow        = Format-Bytes $freeBytes
    UsedSlots      = $ramSticks.Count
    TotalSlots     = $totalSlots
    MaxCapacity    = if ($maxCapBytes -gt 0) { Format-Bytes $maxCapBytes } else { 'N/A' }
    Sticks         = $ramSticks
}

# 5. GPU (đọc qwMemorySize từ Registry để tránh giới hạn 4GB của WMI AdapterRAM)
$gpuRegEntries = @()
$gpuClassPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
if (Test-Path $gpuClassPath) {
    $subKeys = Get-ChildItem -Path $gpuClassPath -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' }
    foreach ($sk in $subKeys) {
        try {
            $props = Get-ItemProperty -Path $sk.PSPath -ErrorAction Stop
            $memBytes = [uint64]0
            if ($null -ne $props.'HardwareInformation.qwMemorySize') {
                $memBytes = Convert-RegBytesToUInt64 $props.'HardwareInformation.qwMemorySize'
            }
            if ($memBytes -eq 0 -and ($null -ne $props.'HardwareInformation.MemorySize')) {
                $memBytes = Convert-RegBytesToUInt64 $props.'HardwareInformation.MemorySize'
            }
            $gpuRegEntries += [pscustomobject]@{
                KeyName          = $sk.PSChildName
                DriverDesc       = ([string]$props.DriverDesc).Trim()
                MatchingDeviceId = ([string]$props.MatchingDeviceId).Trim()
                MemoryBytes      = $memBytes
                Used             = $false
            }
        } catch {}
    }
}

$gpusRaw = Invoke-SafeCim -ClassName 'Win32_VideoController'
$gpuList = @()
foreach ($g in $gpusRaw) {
    $vramBytes = [uint64]0
    $vramSource = 'WMI'
    $gName = ([string]$g.Name).Trim()
    $gPnp = ([string]$g.PNPDeviceID).Trim()

    $matchedEntry = $null
    if (-not [string]::IsNullOrWhiteSpace($gPnp)) {
        $matchedEntry = $gpuRegEntries | Where-Object {
            (-not $_.Used) -and
            (-not [string]::IsNullOrWhiteSpace($_.MatchingDeviceId)) -and
            ($gPnp.ToUpper().StartsWith($_.MatchingDeviceId.ToUpper()))
        } | Select-Object -First 1
    }
    if (-not $matchedEntry) {
        $matchedEntry = $gpuRegEntries | Where-Object {
            (-not $_.Used) -and
            ($_.DriverDesc -ieq $gName)
        } | Select-Object -First 1
    }

    if ($matchedEntry) {
        $matchedEntry.Used = $true
        if ($matchedEntry.MemoryBytes -gt 0) {
            $vramBytes = $matchedEntry.MemoryBytes
            $vramSource = 'Registry'
        }
    }

    $vramDisplay = 'N/A'
    if ($vramBytes -gt 0) {
        $vramDisplay = Format-Bytes ([double]$vramBytes)
    } elseif ($g.AdapterRAM -and [uint64]$g.AdapterRAM -gt 0) {
        $vramBytes = [uint64]$g.AdapterRAM
        $vramDisplay = Format-Bytes ([double]$vramBytes)
        if ($vramBytes -ge 4293918720) {
            $vramDisplay += ' (có thể >= 4 GB - giới hạn WMI 32-bit)'
        }
    }

    $resStr = 'N/A'
    if ($g.CurrentHorizontalResolution -and $g.CurrentVerticalResolution) {
        $hz = if ($g.CurrentRefreshRate) { " @ $($g.CurrentRefreshRate) Hz" } else { '' }
        $resStr = "$($g.CurrentHorizontalResolution)x$($g.CurrentVerticalResolution)$hz"
    }
    $drvDate = 'N/A'
    if ($g.DriverDate) {
        try { $drvDate = $g.DriverDate.ToString('yyyy-MM-dd') } catch { $drvDate = Get-TextOrNA $g.DriverDate }
    }

    $gpuList += [ordered]@{
        Name           = Get-TextOrNA $g.Name
        VideoProcessor = Get-TextOrNA $g.VideoProcessor
        VRAMBytes      = $vramBytes
        VRAM           = $vramDisplay
        VRAMSource     = $vramSource
        DriverVersion  = Get-TextOrNA $g.DriverVersion
        DriverDate     = $drvDate
        Resolution     = $resStr
        Status         = Get-TextOrNA $g.Status
    }
}

# 6. STORAGE (Ổ cứng vật lý + Phân vùng)
$diskStyleMap = @{}
try {
    $msftDisks = Get-Disk -ErrorAction Stop
    foreach ($d in $msftDisks) {
        $diskStyleMap[[string]$d.Number] = [string]$d.PartitionStyle
    }
} catch {}

$physicalDisks = @()
$usedStorageModule = $false
try {
    $pdList = Get-PhysicalDisk -ErrorAction Stop
    if ($pdList -and @($pdList).Count -gt 0) {
        $usedStorageModule = $true
        foreach ($pd in $pdList) {
            $devId = [string]$pd.DeviceId
            $partStyle = if ($diskStyleMap.ContainsKey($devId)) { $diskStyleMap[$devId] } else { 'N/A' }
            $physicalDisks += [ordered]@{
                DeviceId       = $devId
                Model          = Get-TextOrNA $pd.FriendlyName
                MediaType      = Get-DiskMediaTypeName $pd.MediaType
                BusType        = Get-DiskBusTypeName $pd.BusType
                PartitionStyle = $partStyle
                SizeBytes      = [uint64]$pd.Size
                Size           = Format-DecimalGB ([double]$pd.Size)
                HealthStatus   = Get-TextOrNA $pd.HealthStatus
                Status         = Get-TextOrNA $pd.OperationalStatus
                SerialNumber   = Get-TextOrNA $pd.SerialNumber
                Firmware       = Get-TextOrNA $pd.FirmwareVersion
            }
        }
    }
} catch {}

if (-not $usedStorageModule) {
    $wmiDisks = Invoke-SafeCim -ClassName 'Win32_DiskDrive'
    foreach ($wd in $wmiDisks) {
        $idx = [string]$wd.Index
        $partStyle = if ($diskStyleMap.ContainsKey($idx)) { $diskStyleMap[$idx] } else { 'N/A' }
        $physicalDisks += [ordered]@{
            DeviceId       = $idx
            Model          = Get-TextOrNA $wd.Model
            MediaType      = Get-TextOrNA $wd.MediaType
            BusType        = Get-TextOrNA $wd.InterfaceType
            PartitionStyle = $partStyle
            SizeBytes      = [uint64]$wd.Size
            Size           = Format-DecimalGB ([double]$wd.Size)
            HealthStatus   = Get-TextOrNA $wd.Status
            Status         = Get-TextOrNA $wd.Status
            SerialNumber   = Get-TextOrNA $wd.SerialNumber
            Firmware       = Get-TextOrNA $wd.FirmwareRevision
        }
    }
}

$volumes = @()
$logicalDisks = Invoke-SafeCim -ClassName 'Win32_LogicalDisk' -Filter 'DriveType = 3 OR DriveType = 2'
foreach ($ld in $logicalDisks) {
    $sz = [double]$ld.Size
    $fr = [double]$ld.FreeSpace
    $usedPct = if ($sz -gt 0) { [Math]::Round((($sz - $fr) / $sz) * 100, 1) } else { 0 }
    $dtype = if ($ld.DriveType -eq 3) { 'Local Disk' } else { 'Removable' }
    $volumes += [ordered]@{
        Drive       = Get-TextOrNA $ld.DeviceID
        Label       = Get-TextOrNA $ld.VolumeName
        DriveType   = $dtype
        FileSystem  = Get-TextOrNA $ld.FileSystem
        Total       = Format-Bytes $sz
        Free        = Format-Bytes $fr
        UsedPercent = $usedPct
    }
}

# 7. MONITORS
$monitors = @()
$monRaw = Invoke-SafeCim -Namespace 'root\wmi' -ClassName 'WmiMonitorID'
foreach ($mon in $monRaw) {
    $mName = Decode-WmiString $mon.UserFriendlyName
    $mMfg = Decode-WmiString $mon.ManufacturerName
    $mSer = Decode-WmiString $mon.SerialNumberID
    $mYr = if ($mon.YearOfManufacture -and $mon.YearOfManufacture -gt 1990) { [string]$mon.YearOfManufacture } else { 'N/A' }
    $monitors += [ordered]@{
        Manufacturer = if ($mMfg) { $mMfg } else { 'N/A' }
        Model        = if ($mName) { $mName } else { 'Generic Monitor' }
        SerialNumber = if ($mSer) { $mSer } else { 'N/A' }
        Year         = $mYr
    }
}

# 8. BATTERY (cho Laptop)
$batteries = @()
$batRaw = Invoke-SafeCim -ClassName 'Win32_Battery'
if ($batRaw.Count -gt 0) {
    $batStaticList = Invoke-SafeCim -Namespace 'root\wmi' -ClassName 'BatteryStaticData'
    $batFullList = Invoke-SafeCim -Namespace 'root\wmi' -ClassName 'BatteryFullChargedCapacity'
    $batCycleList = Invoke-SafeCim -Namespace 'root\wmi' -ClassName 'BatteryCycleCount'

    for ($bIdx = 0; $bIdx -lt $batRaw.Count; $bIdx++) {
        $b = $batRaw[$bIdx]
        $batStatic = if ($bIdx -lt $batStaticList.Count) { $batStaticList[$bIdx] } else { $null }
        $batFull = if ($bIdx -lt $batFullList.Count) { $batFullList[$bIdx] } else { $null }
        $batCycle = if ($bIdx -lt $batCycleList.Count) { $batCycleList[$bIdx] } else { $null }

        $designCap = if ($batStatic -and $batStatic.DesignedCapacity) { [double]$batStatic.DesignedCapacity } else { 0 }
        $fullCap = if ($batFull -and $batFull.FullChargedCapacity) { [double]$batFull.FullChargedCapacity } else { 0 }
        $healthPct = if ($designCap -gt 0 -and $fullCap -gt 0) { [Math]::Round(($fullCap / $designCap) * 100, 1) } else { $null }
        $cycles = if ($batCycle -and ($null -ne $batCycle.CycleCount) -and $batCycle.CycleCount -gt 0) { [int]$batCycle.CycleCount } else { $null }

        $batteries += [ordered]@{
            Name                = Get-TextOrNA $b.Name
            ChargePercent       = $b.EstimatedChargeRemaining
            DesignedCapacityMWh = if ($designCap -gt 0) { [int]$designCap } else { $null }
            FullChargedMWh      = if ($fullCap -gt 0) { [int]$fullCap } else { $null }
            HealthPercent       = $healthPct
            CycleCount          = $cycles
            Status              = Get-TextOrNA $b.Status
        }
    }
}

# 9. NETWORK ADAPTERS
$netConfigs = Invoke-SafeCim -ClassName 'Win32_NetworkAdapterConfiguration' -Filter 'IPEnabled = TRUE'
$netAdapters = Invoke-SafeCim -ClassName 'Win32_NetworkAdapter'
$netByIndex = @{}
foreach ($na in $netAdapters) {
    $netByIndex[[int]$na.Index] = $na
}

$networks = @()
foreach ($nc in $netConfigs) {
    $na = $netByIndex[[int]$nc.Index]
    $ipv4 = @()
    $ipv6 = @()
    if ($nc.IPAddress) {
        foreach ($ip in $nc.IPAddress) {
            if ($ip -match ':') { $ipv6 += $ip } else { $ipv4 += $ip }
        }
    }
    $speedStr = 'N/A'
    if ($na -and $na.Speed -and [double]$na.Speed -gt 0 -and [double]$na.Speed -lt 1e15) {
        $mbps = [double]$na.Speed / 1000000.0
        if ($mbps -ge 1000) {
            $speedStr = ('{0:N2} Gbps' -f ($mbps / 1000.0))
        } else {
            $speedStr = ('{0:N0} Mbps' -f $mbps)
        }
    }
    $networks += [ordered]@{
        Interface   = if ($na -and $na.NetConnectionID) { Get-TextOrNA $na.NetConnectionID } else { 'N/A' }
        Description = Get-TextOrNA $nc.Description
        MACAddress  = Get-TextOrNA $nc.MACAddress
        LinkSpeed   = $speedStr
        IPv4        = if ($ipv4.Count -gt 0) { $ipv4 -join ', ' } else { 'N/A' }
        IPv6        = if ($ipv6.Count -gt 0) { $ipv6 -join ', ' } else { 'N/A' }
        Gateway     = if ($nc.DefaultIPGateway) { $nc.DefaultIPGateway -join ', ' } else { 'N/A' }
        DNS         = if ($nc.DNSServerSearchOrder) { $nc.DNSServerSearchOrder -join ', ' } else { 'N/A' }
        DHCP        = [bool]$nc.DHCPEnabled
    }
}

# 10. AUDIO DEVICES
$audioList = @()
$soundRaw = Invoke-SafeCim -ClassName 'Win32_SoundDevice'
foreach ($sd in $soundRaw) {
    $audioList += [ordered]@{
        Name         = Get-TextOrNA $sd.Name
        Manufacturer = Get-TextOrNA $sd.Manufacturer
        Status       = Get-TextOrNA $sd.Status
    }
}

# ==============================================================================
# HIỂN THỊ & GHI BÁO CÁO
# ==============================================================================
Write-Banner "BÁO CÁO CẤU HÌNH MÁY TÍNH - $($systemInfo.ComputerName)"
Write-Note "Thời gian quét: $($ScanTime.ToString('yyyy-MM-dd HH:mm:ss')) | Quyền Admin: $(if ($IsAdmin) {'Có'} else {'Không (một số mục như TPM/Pin có thể bị giới hạn)'})"

Write-Section 'HỆ THỐNG & HỆ ĐIỀU HÀNH'
Write-Field 'Tên máy (Hostname)' $systemInfo.ComputerName
Write-Field 'Người dùng' $systemInfo.UserName
Write-Field 'Domain / Workgroup' $systemInfo.Domain
Write-Field 'Hãng / Dòng máy' "$($systemInfo.Manufacturer) / $($systemInfo.Model)"
Write-Field 'Loại máy' $systemInfo.PCSystemType
Write-Field 'Hệ điều hành' "$($systemInfo.OSName) ($($systemInfo.Architecture))"
Write-Field 'Phiên bản / Build' "$($systemInfo.OSVersion) (Build $($systemInfo.OSBuild))"
Write-Field 'Ngày cài đặt' $systemInfo.InstallDate
Write-Field 'Khởi động lần cuối' "$($systemInfo.LastBootTime) (Uptime: $($systemInfo.Uptime))"
Write-Field 'Bản quyền Windows' $systemInfo.License

Write-Section 'MAINBOARD & BIOS / UEFI (đọc trực tiếp từ Windows)'
Write-Field 'Mainboard' "$($firmwareInfo.BoardManufacturer) - $($firmwareInfo.BoardProduct)"
Write-Field 'Phiên bản Mainboard' $firmwareInfo.BoardVersion
Write-Field 'Serial Mainboard' $firmwareInfo.BoardSerial
Write-Field 'BIOS Hãng' $firmwareInfo.BiosManufacturer
Write-Field 'BIOS Phiên bản' "$($firmwareInfo.BiosVersion) (SMBIOS $($firmwareInfo.SMBIOSVersion))"
Write-Field 'BIOS Ngày phát hành' $firmwareInfo.BiosReleaseDate
Write-Field 'Serial máy (Service Tag)' $firmwareInfo.SystemSerial
Write-Field 'Chế độ khởi động (Boot)' $firmwareInfo.BootMode
Write-Field 'Secure Boot' $firmwareInfo.SecureBoot
Write-Field 'TPM' "$($tpmInfo.Status)$(if ($tpmInfo.Version -ne 'N/A') { " | Spec: $($tpmInfo.Version)" })"

Write-Section 'CPU (VI XỬ LÝ)'
if ($cpuList.Count -eq 0) {
    Write-Note 'Không đọc được thông tin CPU.'
} else {
    $i = 1
    foreach ($c in $cpuList) {
        if ($cpuList.Count -gt 1) { Write-Note "[CPU #$i]" }
        Write-Field 'Tên CPU' $c.Name
        Write-Field 'Socket' $c.Socket
        Write-Field 'Số nhân / Số luồng' "$($c.Cores) nhân / $($c.Threads) luồng"
        Write-Field 'Xung nhịp (Max / Hiện tại)' "$(if ($c.BaseMaxMHz) { "$($c.BaseMaxMHz) MHz" } else { 'N/A' }) / $(if ($c.CurrentMHz) { "$($c.CurrentMHz) MHz" } else { 'N/A' })"
        Write-Field 'Cache L2 / L3' "$(if ($c.L2CacheKB) { "$($c.L2CacheKB) KB" } else { 'N/A' }) / $(if ($c.L3CacheKB) { "$($c.L3CacheKB) KB" } else { 'N/A' })"
        Write-Field 'Ảo hóa (VT-x / AMD-V)' $c.Virtualization
        Write-Field 'SLAT' $c.SLAT
        $i++
    }
}

Write-Section 'RAM (BỘ NHỚ)'
Write-Field 'Tổng RAM lắp đặt' $ramInfo.Installed
Write-Field 'RAM khả dụng (OS)' "$($ramInfo.UsableByOS) (đang trống: $($ramInfo.FreeNow))"
Write-Field 'Khe RAM (Đang dùng / Tổng)' "$($ramInfo.UsedSlots) / $(if ($ramInfo.TotalSlots -gt 0) { $ramInfo.TotalSlots } else { 'N/A' })"
Write-Field 'Hỗ trợ tối đa (Mainboard)' $ramInfo.MaxCapacity
$idx = 1
foreach ($s in $ramSticks) {
    $spd = if ($s.ConfiguredClockSpeed -and $s.SpeedMHz -and $s.ConfiguredClockSpeed -ne $s.SpeedMHz) {
        "$($s.ConfiguredClockSpeed) MT/s (định mức $($s.SpeedMHz))"
    } elseif ($s.ConfiguredClockSpeed) {
        "$($s.ConfiguredClockSpeed) MT/s"
    } elseif ($s.SpeedMHz) {
        "$($s.SpeedMHz) MT/s"
    } else {
        'N/A'
    }
    Write-Field "Thanh RAM #$idx [$($s.Slot)]" "$($s.Capacity) $($s.Type) $($s.FormFactor) @ $spd"
    Write-Note "  Hãng: $($s.Manufacturer) | Mã: $($s.PartNumber) | Serial: $($s.SerialNumber)"
    $idx++
}

Write-Section 'GPU (CARD ĐỒ HỌA)'
if ($gpuList.Count -eq 0) {
    Write-Note 'Không phát hiện GPU.'
} else {
    $idx = 1
    foreach ($g in $gpuList) {
        Write-Field "GPU #$idx" $g.Name
        Write-Field '  VRAM' "$($g.VRAM) [nguồn: $($g.VRAMSource)]"
        Write-Field '  Driver' "$($g.DriverVersion) ($($g.DriverDate))"
        Write-Field '  Độ phân giải hiện tại' $g.Resolution
        Write-Field '  Trạng thái' $g.Status
        $idx++
    }
}

Write-Section 'Ổ CỨNG VẬT LÝ'
if ($physicalDisks.Count -eq 0) {
    Write-Note 'Không đọc được danh sách ổ cứng.'
} else {
    $idx = 1
    foreach ($d in $physicalDisks) {
        Write-Field "Ổ #$idx" "$($d.Model)"
        Write-Field '  Dung lượng / Loại / Chuẩn' "$($d.Size) | $($d.MediaType) | $($d.BusType) | $($d.PartitionStyle)"
        Write-Field '  Sức khỏe / Trạng thái' "$($d.HealthStatus) / $($d.Status)"
        Write-Field '  Serial / Firmware' "$($d.SerialNumber) / $($d.Firmware)"
        $idx++
    }
}

Write-Section 'PHÂN VÙNG / Ổ ĐĨA LOGIC'
foreach ($v in $volumes) {
    $lbl = if ($v.Label -ne 'N/A') { " ($($v.Label))" } else { '' }
    Write-Field "$($v.Drive)$lbl [$($v.FileSystem)]" "Tổng: $($v.Total) | Trống: $($v.Free) | Đã dùng: $($v.UsedPercent)%"
}

if ($monitors.Count -gt 0) {
    Write-Section 'MÀN HÌNH'
    $idx = 1
    foreach ($mon in $monitors) {
        Write-Field "Màn hình #$idx" "$($mon.Manufacturer) $($mon.Model) | Serial: $($mon.SerialNumber) | Năm: $($mon.Year)"
        $idx++
    }
}

if ($batteries.Count -gt 0) {
    Write-Section 'PIN (LAPTOP)'
    foreach ($b in $batteries) {
        Write-Field 'Tên pin' "$($b.Name) (Hiện tại: $($b.ChargePercent)%)"
        if ($b.DesignedCapacityMWh -and $b.FullChargedMWh) {
            Write-Field 'Dung lượng (Full / Design)' "$($b.FullChargedMWh) mWh / $($b.DesignedCapacityMWh) mWh"
            Write-Field 'Độ chai / Sức khỏe pin' "Còn $($b.HealthPercent)% so với thiết kế"
        } elseif (-not $IsAdmin) {
            Write-Note 'Gợi ý: chạy bằng quyền Administrator để đọc sức khỏe pin (mWh) & số chu kỳ sạc.'
        }
        if ($null -ne $b.CycleCount) {
            Write-Field 'Số chu kỳ sạc (Cycle)' ([string]$b.CycleCount)
        }
    }
}

Write-Section 'MẠNG (ĐANG KẾT NỐI)'
if ($networks.Count -eq 0) {
    Write-Note 'Không có card mạng nào đang bật IP.'
} else {
    foreach ($n in $networks) {
        Write-Field $n.Interface "$($n.Description)"
        Write-Field '  MAC / Tốc độ link' "$($n.MACAddress) | $($n.LinkSpeed)"
        Write-Field '  IPv4 / Gateway' "$($n.IPv4) | GW: $($n.Gateway)"
        Write-Field '  DNS / DHCP' "$($n.DNS) | DHCP: $(if ($n.DHCP) {'Bật'} else {'Tắt'})"
    }
}

if ($audioList.Count -gt 0) {
    Write-Section 'ÂM THANH'
    foreach ($a in $audioList) {
        Write-Field $a.Status "$($a.Name) ($($a.Manufacturer))"
    }
}

# Xây dựng object JSON đầy đủ
$report = [ordered]@{
    ScanTime    = $ScanTime.ToString('yyyy-MM-ddTHH:mm:ssK')
    System      = $systemInfo
    Firmware    = $firmwareInfo
    CPU         = $cpuList
    RAM         = $ramInfo
    GPU         = $gpuList
    Disks       = $physicalDisks
    Volumes     = $volumes
    Monitors    = $monitors
    Batteries   = $batteries
    Network     = $networks
    Audio       = $audioList
}

# Lưu file báo cáo (tự fallback sang Desktop/Temp nếu thư mục hiện tại không ghi được)
$safeName = ($env:COMPUTERNAME -replace '[^\w\-]', '_')
$stamp = $ScanTime.ToString('yyyyMMdd_HHmmss')
$baseName = "CauHinh_${safeName}_${stamp}"

$candidateDirs = @($OutputDir, [Environment]::GetFolderPath('Desktop'), $env:TEMP)
$savedDir = $null
foreach ($dir in $candidateDirs) {
    if ([string]::IsNullOrWhiteSpace($dir)) { continue }
    try {
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null
        }
        $testPath = Join-Path $dir ".write_test_${stamp}.tmp"
        [System.IO.File]::WriteAllText($testPath, 'ok')
        Remove-Item -LiteralPath $testPath -Force -ErrorAction SilentlyContinue
        $savedDir = $dir
        break
    } catch {}
}

Write-Host ''
if ($savedDir) {
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    if (-not $NoTxt) {
        $txtPath = Join-Path $savedDir "$baseName.txt"
        [System.IO.File]::WriteAllLines($txtPath, $Lines.ToArray(), $utf8Bom)
        Write-Host "[ĐÃ LƯU TXT ] $txtPath" -ForegroundColor Green
    }
    if (-not $NoJson) {
        $jsonPath = Join-Path $savedDir "$baseName.json"
        $jsonText = $report | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($jsonPath, $jsonText, $utf8Bom)
        Write-Host "[ĐÃ LƯU JSON] $jsonPath" -ForegroundColor Green
    }
} else {
    Write-Host '[CẢNH BÁO] Không ghi được file báo cáo vào ổ đĩa.' -ForegroundColor Red
}

if (-not $NoPause) {
    Write-Host ''
    try {
        Read-Host 'Hoàn tất! Nhấn Enter để thoát' | Out-Null
    } catch {}
}
