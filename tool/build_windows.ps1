# Builds the app for Windows, on Windows:
#   powershell -ExecutionPolicy Bypass -File tool\build_windows.ps1 [arguments for the build]
# It lands in apps\client\build\windows: a zip with a folder that runs wherever it is put, and an installer.
# Two things have to be there: Microsoft's Build Tools (or Visual Studio) with "Desktop development with C++", and
# .toolchain\windows_player, which "tool/build_player.sh windows" makes on Linux.
# All else is fetched into .toolchain, or into the folder that WINDOWS_TOOLCHAIN names, and nothing is written outside.
# DEV_BRIDGE=http://127.0.0.1:8787 builds the development version instead: a separate app beside the real one, with
# settings of its own, that reports to tool/device/bridge.py. APP_SUFFIX=rig names another one.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$client = "$root\apps\client"
$bundle = "$client\build\windows\x64\runner\Release"
$player = "$root\.toolchain\windows_player"
$toolchain = if ($env:WINDOWS_TOOLCHAIN) { $env:WINDOWS_TOOLCHAIN } else { "$root\.toolchain\windows" }

if (-not (Test-Path "$player\version")) { throw "There is no player in $player" }

# Programs say with a number how they ended, which PowerShell passes over.
function Invoke-Program([string] $program, [string[]] $arguments) {
  # What they write as an error may be no more than a remark.
  $ErrorActionPreference = 'Continue'
  & $program @arguments 2>&1 | ForEach-Object { "$_" } | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "$(Split-Path -Leaf $program) ended with $LASTEXITCODE" }
}

function Read-Setting([string] $file, [string] $pattern) {
  $match = Select-String -Path $file -Pattern $pattern | Select-Object -First 1
  if (-not $match) { throw "$file does not say what was looked for: $pattern" }
  $match.Matches[0].Groups[1].Value
}

# Downloads one of the tools and unpacks it, unless that has been done.
function Install-Tool([string] $name, [scriptblock] $unpack) {
  $version, $checksum, $address = (Read-Setting "$PSScriptRoot\toolchain\windows.txt" "^$name (.+)") -split ' '
  $folder = "$toolchain\$name"
  $done = "$folder\.fetched"
  if ((Test-Path $done) -and (Get-Content $done) -eq $version) { return $version }

  Write-Host "Fetching $name $version"
  if (Test-Path $folder) { Remove-Item $folder -Recurse -Force }
  New-Item -ItemType Directory -Force $folder | Out-Null
  $file = "$env:TEMP\$(Split-Path -Leaf $address)"
  Invoke-Program curl.exe @('--fail', '--location', '--silent', '--show-error', '--output', $file, $address)
  $found = (Get-FileHash $file -Algorithm SHA256).Hash
  if ($found -ne $checksum) { throw "$address is not what it was: $found" }

  & $unpack $file $folder
  Remove-Item $file
  Set-Content $done $version
  $version
}

$folders = @{ TEMP = 'temp'; TMP = 'temp'; PUB_CACHE = 'pub-cache'; APPDATA = 'settings'; LOCALAPPDATA = 'settings' }
foreach ($entry in $folders.GetEnumerator()) {
  $folder = "$toolchain\$($entry.Value)"
  New-Item -ItemType Directory -Force $folder | Out-Null
  Set-Item "env:$($entry.Key)" $folder
}
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'

Install-Tool git { param($file, $folder) Invoke-Program tar.exe @('-xf', $file, '-C', $folder) } | Out-Null
$flutter_version = Install-Tool flutter {
  param($file, $folder) Invoke-Program tar.exe @('-xf', $file, '-C', $folder, '--strip-components', '1')
}
# Its installer can also be told to change nothing but a folder.
Install-Tool innosetup {
  param($file, $folder)
  $silent = '/PORTABLE=1', '/CURRENTUSER', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/DIR=`"$folder`""
  $setup = Start-Process $file $silent -Wait -PassThru
  if ($setup.ExitCode -ne 0) { throw "Inno Setup could not be unpacked: $($setup.ExitCode)" }
} | Out-Null

$expected = Read-Setting "$PSScriptRoot\env.sh" '^flutter_version=(.+)$'
if ($flutter_version -ne $expected) { throw "tool/toolchain/windows.txt has Flutter $flutter_version, tool/env.sh $expected" }
$env:PATH = "$toolchain\git\cmd;$toolchain\flutter\bin;$env:PATH"
# The code may have been put here by someone else, such as another account of this computer.
$env:GIT_CONFIG_COUNT = '1'; $env:GIT_CONFIG_KEY_0 = 'safe.directory'; $env:GIT_CONFIG_VALUE_0 = '*'

$version = Read-Setting "$client\pubspec.yaml" '^version: ([^+\s]+)'
$name = "allsorts-$version-windows-x64"
$wishes = $args
if ($env:DEV_BRIDGE) {
  if (-not $env:APP_SUFFIX) { $env:APP_SUFFIX = 'dev' }
  $wishes = @("--dart-define=DEV_BRIDGE=$env:DEV_BRIDGE") + $args
  $name += "-$env:APP_SUFFIX"
} else {
  $env:APP_SUFFIX = ''
}

Push-Location $client
try {
  $flutter = "$toolchain\flutter\bin\flutter.bat"
  Invoke-Program $flutter @('--no-version-check', 'pub', 'get', '--enforce-lockfile')
  # What an earlier build left there would go along with this one.
  if (Test-Path $bundle) { Remove-Item $bundle -Recurse -Force }
  Invoke-Program $flutter (@('--no-version-check', 'build', 'windows', '--no-pub', '--release', '--target', 'lib/main_windows.dart') + $wishes)
} finally { Pop-Location }
Copy-Item "$player\lib\*.dll" $bundle
Copy-Item "$player\licences" $bundle -Recurse

$out = "$client\build\windows"
Remove-Item "$out\allsorts-*" -Recurse -Force
# In a folder of its own, so that whoever unpacks it where they are does not have the files lying about.
$folder = "$env:TEMP\zip\Allsorts"
if (Test-Path $folder) { Remove-Item $folder -Recurse -Force }
Copy-Item $bundle $folder -Recurse
Invoke-Program tar.exe @('-a', '-cf', "$out\$name.zip", '-C', (Split-Path $folder), 'Allsorts')
Remove-Item (Split-Path $folder) -Recurse -Force
Invoke-Program "$toolchain\innosetup\ISCC.exe" @(
  '/Qp', "/DVersion=$version", "/DSuffix=$env:APP_SUFFIX", "/DBundle=$bundle", "/O$out", "/F$name-setup", "$client\windows\installer.iss"
)
Get-ChildItem "$out\$name*" | ForEach-Object { '{0,8:N1} MB  {1}' -f ($_.Length / 1MB), $_.FullName }
