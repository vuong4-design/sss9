# Internal transport for collect.py. Pipe only to the local filter.
# Do not transmit console commands, change DTR/RTS or persist the raw stream.
#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^COM[1-9][0-9]*$')][string]$Port,
    [Parameter(Mandatory)][ValidateRange(1,3600)][int]$Seconds
)
$ErrorActionPreference = 'Stop'
$serial = [IO.Ports.SerialPort]::new($Port, 115200, [IO.Ports.Parity]::None, 8, [IO.Ports.StopBits]::One)
$serial.ReadTimeout = 250
$stdout = [Console]::OpenStandardOutput()
$buffer = [byte[]]::new(8192)
try {
    $serial.Open()
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($timer.Elapsed.TotalSeconds -lt $Seconds) {
        try {
            $count = $serial.Read($buffer, 0, $buffer.Length)
            if ($count -eq 0) { throw 'Serial connection closed' }
            $stdout.Write($buffer, 0, $count)
            $stdout.Flush()
        } catch [TimeoutException] { continue }
    }
} finally {
    $serial.Dispose()
}
