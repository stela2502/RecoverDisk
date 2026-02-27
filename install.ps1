param(
  [ValidateSet('CurrentUser','AllUsers')]
  [string]$Scope = 'CurrentUser'
)

function Get-InstallPath([string]$Scope) {
  if ($Scope -eq 'AllUsers') {
    return Join-Path $env:ProgramFiles 'WindowsPowerShell\Modules\RecoverDisk\0.1.0'
  }
  return Join-Path $HOME 'Documents\WindowsPowerShell\Modules\RecoverDisk\0.1.0'
}

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$dst  = Get-InstallPath $Scope

New-Item -ItemType Directory -Path $dst -Force | Out-Null

Copy-Item (Join-Path $here 'RecoverDisk.psm1') $dst -Force
Copy-Item (Join-Path $here 'RecoverDisk.psd1') $dst -Force

Write-Host "[OK] Installed RecoverDisk to: $dst"
Write-Host "Try:"
Write-Host "  Import-Module RecoverDisk"
Write-Host "  Get-Command Recover-Disk"
Write-Host "  Get-Help Recover-Disk -Full"