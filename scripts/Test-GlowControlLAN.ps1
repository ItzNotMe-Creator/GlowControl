# Read-only H7025 diagnostics. Use on the owner's Wi-Fi with their permission.
[CmdletBinding()]
param(
    [string]$DeviceIP,
    [string]$LocalIP
)

$ErrorActionPreference = 'Stop'
if (-not $LocalIP) {
    $wifi = Get-NetAdapter -Physical | Where-Object {
        $_.Status -eq 'Up' -and ($_.NdisPhysicalMedium -eq 9 -or $_.PhysicalMediaType -eq 'Native 802.11')
    } | Select-Object -First 1
    if (-not $wifi) {
        throw 'No active Wi-Fi adapter detected. Run again with -LocalIP set to your Wi-Fi IPv4 address.'
    }
    $LocalIP = Get-NetIPAddress -InterfaceIndex $wifi.ifIndex -AddressFamily IPv4 |
        Where-Object { $_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*' } |
        Select-Object -ExpandProperty IPAddress -First 1
    if (-not $LocalIP) { throw 'Wi-Fi has no usable IPv4 address.' }
}
$local = [System.Net.IPAddress]::Parse($LocalIP)
$group = [System.Net.IPAddress]::Parse('239.255.255.250')
$udp = [System.Net.Sockets.UdpClient]::new(
    [System.Net.IPEndPoint]::new($local, 4002)
)

function Read-Reply {
    param([string]$Command, [hashtable]$Fields, [string]$Target, [int]$Port)
    $payload = @{ msg = @{ cmd = $Command; data = $Fields } } | ConvertTo-Json -Compress -Depth 4
    $bytes = [Text.Encoding]::UTF8.GetBytes($payload)
    [void]$udp.Send($bytes, $bytes.Length, $Target, $Port)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($clock.ElapsedMilliseconds -lt 1800) {
        $udp.Client.ReceiveTimeout = [Math]::Max(1, 1800 - [int]$clock.ElapsedMilliseconds)
        $sender = [Net.IPEndPoint]::new([Net.IPAddress]::Any, 0)
        try {
            $packet = $udp.Receive([ref]$sender)
        } catch {
            $cause = $_.Exception.GetBaseException()
            if ($cause -is [Net.Sockets.SocketException] -and
                $cause.SocketErrorCode -eq [Net.Sockets.SocketError]::TimedOut) { break }
            throw
        }
        try {
            $reply = [Text.Encoding]::UTF8.GetString($packet) | ConvertFrom-Json
        } catch { continue }
        $from = $sender.Address.ToString()
        if ($reply.msg.cmd -ne $Command) { continue }
        if ($Command -eq 'scan' -and ($reply.msg.data.sku -ne 'H7025' -or $reply.msg.data.ip -ne $from)) { continue }
        if ($Command -eq 'devStatus' -and $from -ne $Target) { continue }
        [PSCustomObject]@{ From = $from; Reply = $reply.msg.data }
        if ($Command -eq 'devStatus') { break }
    }
}

try {
    Write-Host "Listening on ${LocalIP}:4002"
    if (-not $DeviceIP) {
        $udp.JoinMulticastGroup($group, $local)
        $udp.Client.SetSocketOption(
            [Net.Sockets.SocketOptionLevel]::IP,
            [Net.Sockets.SocketOptionName]::MulticastInterface,
            $local.GetAddressBytes()
        )
        $found = @(Read-Reply -Command scan -Fields @{ account_topic = 'reserve' } -Target $group.ToString() -Port 4001)
        if ($found.Count -eq 0) { throw 'No H7025 discovered. Check LAN Control, Windows Firewall UDP 4002, and Wi-Fi client isolation. Retry with -DeviceIP if known.' }
        $found | ForEach-Object { Write-Host "Discovered H7025 at $($_.From)" }
        if (($found.From | Sort-Object -Unique).Count -ne 1) {
            throw 'Several H7025 lights replied. Run again with -DeviceIP for the light you authorize.'
        }
        $DeviceIP = $found[0].From
    }
    if ($DeviceIP -notmatch '^(10\.|172\.(1[6-9]|2\d|3[01])\.|192\.168\.)' -or
        [Net.IPAddress]::Parse($DeviceIP).AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) {
        throw 'Enter the private IPv4 address of the authorized light.'
    }
    $status = Read-Reply -Command devStatus -Fields @{} -Target $DeviceIP -Port 4003
    if (-not $status) { throw 'No status response. Verify LAN Control, IP address, UDP 4002, and Wi-Fi isolation.' }
    $status | ConvertTo-Json -Depth 6
    $live = $status.Reply
    Write-Host ''
    Write-Host "Use this address for Connect by IP: $DeviceIP"
    Write-Host ("Power: {0} - Brightness: {1}% - Color: {2},{3},{4}" -f $(if ($live.onOff -eq 1) { 'On' } else { 'Off' }), $live.brightness, $live.color.r, $live.color.g, $live.color.b)
} finally {
    $udp.Dispose()
}
