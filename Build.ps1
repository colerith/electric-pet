param([string]$Output = (Join-Path $PSScriptRoot 'dist\ElectricPet.exe'))
$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$automation = Get-ChildItem (Join-Path $env:WINDIR 'Microsoft.NET\assembly\GAC_MSIL\System.Management.Automation') -Filter System.Management.Automation.dll -Recurse | Select-Object -First 1
if (!$automation -or !(Test-Path -LiteralPath $compiler)) { throw '需要 Windows PowerShell 5.1 和 .NET Framework。' }
$null = New-Item -ItemType Directory -Force (Split-Path -Parent ([IO.Path]::GetFullPath($Output)))
Push-Location $PSScriptRoot
try {
    & $compiler /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 "/out:$Output" /win32icon:assets/pet.ico `
        "/reference:$($automation.FullName)" /reference:System.Net.Http.dll /reference:System.Security.dll /reference:System.Windows.Forms.dll `
        /resource:ElectricPet.ps1,ElectricPet.ps1 /resource:Ai.ps1,Ai.ps1 /resource:DesktopUi.ps1,DesktopUi.ps1 /resource:Companionship.ps1,Companionship.ps1 /resource:Voice.ps1,Voice.ps1 /resource:assets/idle.png,idle.png `
        /resource:assets/hover.png,hover.png /resource:assets/click.png,click.png /resource:assets/pet.ico,pet.ico Launcher.cs
    if ($LASTEXITCODE -ne 0) { throw "EXE 编译失败，退出码 $LASTEXITCODE。" }
} finally { Pop-Location }
