<#
.SYNOPSIS
    Automates a FRESH Patterson Eaglesoft workstation install by driving the
    normal installer windows (UI automation).

.DESCRIPTION
    This is NOT a silent / unattended MSI install and it is not Patterson's
    ESSilentInstall. The real installer is launched in a logged-in Windows
    session and this script clicks the same screens a technician would:
    launcher, prerequisites (if shown), OS warning, license key, Install,
    and Finish.

    Tested by the author on EaglesoftSetup 21.00.18 fresh installs only.
    Other versions may have different window titles or buttons. It does not
    repair, upgrade, uninstall, configure the database/server connection,
    or log in to Eaglesoft.

    Edit the two variables at the top of Run-Eaglesoft-Install.bat:
      EAGLESOFT_SETUP_PATH   full path to your Eaglesoft setup .exe
      EAGLESOFT_LICENSE_KEY  leave blank to be prompted (recommended)

    No office path and no license key are stored in this file. The key is
    never written to the log and is never passed on a command line.

.NOTES
    Requirements: Windows PowerShell 5.1, run as administrator, in a real
    logged-in and unlocked desktop session. Session 0 / most RMM "run as
    SYSTEM" jobs cannot see or click the installer windows and are refused.
    You must have your own valid Eaglesoft license and accept Patterson's
    license terms. Not affiliated with or supported by Patterson.
#>
[CmdletBinding()]
param(
    [string]$InstallerPath = $env:EAGLESOFT_SETUP_PATH,
    [switch]$IAcceptPattersonLicense,
    [switch]$RebootAfterInstall,
    [switch]$DryRun
)

# Note: no $ErrorActionPreference='Stop' - the window-polling loops below
# were tested with PowerShell defaults.
$WorkDir = Join-Path $env:ProgramData 'Eaglesoft-Install-Automation'
$LogDir  = Join-Path $WorkDir 'Logs'
New-Item -Path $LogDir -ItemType Directory -Force | Out-Null
$LogFile = Join-Path $LogDir ("Eaglesoft-Install-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO', [string]$Step = '')
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = if ($Step) { "[$stamp] [$Step] [$Level] $Message" } else { "[$stamp] [$Level] $Message" }
    Add-Content -Path $LogFile -Value $line
    $color = switch ($Level) { 'ERROR' {'Red'} 'SUCCESS' {'Green'} 'WARNING' {'Yellow'} 'STEP' {'Cyan'} default {'White'} }
    Write-Host $line -ForegroundColor $color
}
function Write-StepStart { param([string]$StepNumber,[string]$Description)
    Write-Log '================================================' 'STEP' $StepNumber
    Write-Log "STEP $StepNumber - $Description" 'STEP' $StepNumber
    Write-Log '================================================' 'STEP' $StepNumber
}
function Write-StepComplete { param([string]$StepNumber) Write-Log "STEP $StepNumber complete." 'SUCCESS' $StepNumber }
function Write-StepError { param([string]$StepNumber,[string]$Message) Write-Log $Message 'ERROR' $StepNumber }
function Stop-WithError { param([string]$Message) Write-Log $Message 'ERROR'; Write-Log "Log file: $LogFile"; exit 1 }

# ---------------------------------------------------------------------------
# Preflight. Nothing is installed, killed, or changed in this section.
# ---------------------------------------------------------------------------
if ([string]::IsNullOrWhiteSpace($InstallerPath)) {
    Stop-WithError 'No installer path. Set EAGLESOFT_SETUP_PATH in Run-Eaglesoft-Install.bat.'
}
if ($InstallerPath -like '*\SERVER\*') {
    Stop-WithError 'The installer path is still the SERVER placeholder. Edit Run-Eaglesoft-Install.bat first.'
}
if (-not (Test-Path -LiteralPath $InstallerPath -PathType Leaf)) {
    Stop-WithError "Installer not found or not readable by this user: $InstallerPath"
}
if ([IO.Path]::GetExtension($InstallerPath) -ne '.exe') {
    Stop-WithError 'Installer path must point to the Eaglesoft setup .exe file itself, not a folder.'
}
if ([Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0 -or -not [Environment]::UserInteractive) {
    Stop-WithError 'Refusing to run in session 0 / a non-interactive session. Log in to the desktop and run the .bat there.'
}
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
$isAdmin   = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and -not $DryRun) { Stop-WithError 'Run this as administrator (the .bat elevates for you).' }

# Fresh installs only: the Modify/Repair screens are different, and blind
# clicks there can damage a working install.
$uninstallRoots = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$existing = @(Get-ItemProperty $uninstallRoots -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -like 'Patterson Eaglesoft*' })
if ($existing.Count) {
    Stop-WithError "Eaglesoft is already installed ($($existing[0].DisplayName) $($existing[0].DisplayVersion)). This script is for fresh installs only; it will not repair or upgrade."
}
$running = @(Get-Process -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -eq 'Eaglesoft' -or $_.Name -like 'EaglesoftSetup*' -or $_.Name -eq 'essetup' })
if ($running.Count) {
    Stop-WithError "Close Eaglesoft / its setup first (running: $($running.Name -join ', ')). This script does not kill processes."
}

Write-Log "Installer: $InstallerPath"
Write-Log "User: $($identity.Name)  Session: $([Diagnostics.Process]::GetCurrentProcess().SessionId)  Admin: $isAdmin"
$signature = Get-AuthenticodeSignature -LiteralPath $InstallerPath -ErrorAction SilentlyContinue
if ($signature) { Write-Log "Installer signature status: $($signature.Status)" $(if ($signature.Status -eq 'Valid') {'INFO'} else {'WARNING'}) }

if ($DryRun) {
    Write-Log 'DRY RUN OK: path readable, interactive session, no existing Eaglesoft install found. Nothing was installed.' 'SUCCESS'
    exit 0
}
if (-not $IAcceptPattersonLicense) {
    Stop-WithError 'You must accept Patterson''s license terms yourself. Run the .bat and answer YES, or pass -IAcceptPattersonLicense.'
}

# License key: environment (set by the .bat) or a hidden prompt. Never a
# command-line argument, never logged.
$LicenseKey = $env:EAGLESOFT_LICENSE_KEY
Remove-Item Env:EAGLESOFT_LICENSE_KEY -ErrorAction SilentlyContinue
if ([string]::IsNullOrWhiteSpace($LicenseKey)) {
    $secure = Read-Host 'Enter your Eaglesoft license key (input is hidden)' -AsSecureString
    $LicenseKey = (New-Object Net.NetworkCredential('', $secure)).Password
}
$LicenseKey = $LicenseKey.Trim() -replace '\s', ''
if ($LicenseKey -notmatch '^[A-Za-z0-9-]{8,}$') {
    Stop-WithError 'License key is empty or contains characters other than letters, digits and hyphens.'
}

# ============================================
# WINDOWS API - BASE
# ============================================
Add-Type @"
    using System;
    using System.Runtime.InteropServices;
    using System.Text;
    
    public class WinAPI {
        [DllImport("user32.dll", SetLastError = true)]
        public static extern IntPtr FindWindowEx(IntPtr hwndParent, IntPtr hwndChildAfter, string lpszClass, string lpszWindow);
        
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
        
        [DllImport("user32.dll")]
        public static extern int GetWindowTextLength(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);
    }
"@
# ============================================
# WINDOWS API - STEP 2 (Flash Player)
# ============================================
Add-Type @"
    using System;
    using System.Runtime.InteropServices;
    using System.Text;
    
    public class WinAPIStep2 {
        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
        
        [DllImport("user32.dll")]
        public static extern bool EnumWindows(EnumWindowsProc enumProc, IntPtr lParam);
        
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
        
        [DllImport("user32.dll")]
        public static extern int GetWindowTextLength(IntPtr hWnd);
        
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
        
        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
        
        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
        
        public const int SW_MINIMIZE = 6;
        public const int SW_RESTORE = 9;
    }
"@
# ============================================
# WINDOWS API - STEP 3 (Prerequisites)
# ============================================
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public class WinAPIStep3 {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    public delegate bool EnumChildProc(IntPtr hWnd, IntPtr lParam);
    
    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    
    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool EnumChildWindows(IntPtr hWnd, EnumChildProc lpEnumFunc, IntPtr lParam);
    
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    
    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool IsWindowVisible(IntPtr hWnd);
    
    [DllImport("user32.dll", SetLastError = true)]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    
    [DllImport("user32.dll")]
    public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    
    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
    
    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    
    public const int GWL_ID = -12;
    public const int SW_RESTORE = 9;
    public const uint WM_COMMAND = 0x0111;
    public const int BN_CLICKED = 0;
    public const uint BM_CLICK = 0x00F5;
}
"@
# ============================================
# WINDOWS API - STEP 5 (OS Warning)
# ============================================
Add-Type @"
    using System;
    using System.Runtime.InteropServices;
    using System.Text;
    
    public class WinAPI5 {
        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
        
        [DllImport("user32.dll")]
        public static extern bool EnumWindows(EnumWindowsProc enumProc, IntPtr lParam);
        
        [DllImport("user32.dll", SetLastError = true)]
        public static extern IntPtr FindWindowEx(IntPtr hwndParent, IntPtr hwndChildAfter, string lpszClass, string lpszWindow);
        
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
        
        [DllImport("user32.dll")]
        public static extern int GetWindowTextLength(IntPtr hWnd);
        
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
        
        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
        
        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
        
        public const uint BM_CLICK = 0x00F5;
    }
"@

# ============================================
# WINDOWS API - STEP 7 (License)
# ============================================
Add-Type @"
    using System;
    using System.Runtime.InteropServices;
    using System.Text;
    
    public class WinAPI7 {
        public delegate bool EnumChildProc(IntPtr hWnd, IntPtr lParam);
        
        [DllImport("user32.dll")]
        public static extern bool EnumChildWindows(IntPtr hWndParent, EnumChildProc lpEnumFunc, IntPtr lParam);
        
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
        
        [DllImport("user32.dll")]
        public static extern int GetWindowTextLength(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
        
        public const uint BM_CLICK = 0x00F5;
    }
"@
# ============================================
# WINDOWS API - STEP 8 (Install Button)
# ============================================
Add-Type @"
    using System;
    using System.Runtime.InteropServices;
    using System.Text;
    
    public class WinAPI8 {
        public delegate bool EnumChildProc(IntPtr hWnd, IntPtr lParam);
        
        [DllImport("user32.dll")]
        public static extern bool EnumChildWindows(IntPtr hWndParent, EnumChildProc lpEnumFunc, IntPtr lParam);
        
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
        
        [DllImport("user32.dll")]
        public static extern int GetWindowTextLength(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
        
        public const uint BM_CLICK = 0x00F5;
    }
"@

# ============================================
# WINDOWS API - STEP 11 (Completion)
# ============================================
Add-Type @"
    using System;
    using System.Runtime.InteropServices;
    using System.Text;
    
    public class WinAPI11 {
        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
        public delegate bool EnumChildProc(IntPtr hWnd, IntPtr lParam);
        
        [DllImport("user32.dll")]
        public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
        
        [DllImport("user32.dll")]
        public static extern bool EnumChildWindows(IntPtr hWndParent, EnumChildProc lpEnumFunc, IntPtr lParam);
        
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
        
        [DllImport("user32.dll")]
        public static extern int GetWindowTextLength(IntPtr hWnd);
        
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
        
        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);
        [DllImport("user32.dll")]
        public static extern bool IsWindowEnabled(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
        
        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
        
        public const uint BM_CLICK = 0x00F5;
    }
"@
# ============================================
# WINDOWS API - STEP 12 (Reboot)
# ============================================
Add-Type @"
    using System;
    using System.Runtime.InteropServices;
    using System.Text;
    
    public class WinAPI12 {
        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
        public delegate bool EnumChildProc(IntPtr hWnd, IntPtr lParam);
        
        [DllImport("user32.dll")]
        public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
        
        [DllImport("user32.dll")]
        public static extern bool EnumChildWindows(IntPtr hWndParent, EnumChildProc lpEnumFunc, IntPtr lParam);
        
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
        
        [DllImport("user32.dll")]
        public static extern int GetWindowTextLength(IntPtr hWnd);
        
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
        
        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
        
        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
        
        public const uint BM_CLICK = 0x00F5;
    }
"@

# ---------------------------------------------------------------------------
# STEP 1: copy the setup locally, then launch it
# ---------------------------------------------------------------------------
Write-StepStart "1" "Copy and launch installer"
Add-Type -AssemblyName System.Windows.Forms
$LocalInstallerPath = Join-Path $WorkDir ([IO.Path]::GetFileName($InstallerPath))
$source = Get-Item -LiteralPath $InstallerPath
if ($source.FullName -ne $LocalInstallerPath) {
    Write-Log ("Copying installer locally ({0} MB)..." -f [math]::Round($source.Length / 1MB, 1))
    Copy-Item -LiteralPath $InstallerPath -Destination $LocalInstallerPath -Force
}
if ((Get-Item -LiteralPath $LocalInstallerPath).Length -ne $source.Length) {
    Stop-WithError 'Local copy size does not match the source. Check disk space and the share, then retry.'
}
Write-Log 'Do not touch the mouse or keyboard, lock the screen, or switch users until this finishes.' 'WARNING'
try {
    $installerProcess = Start-Process -FilePath $LocalInstallerPath -PassThru
    Write-Log "Installer started. PID: $($installerProcess.Id)" 'SUCCESS'
    Start-Sleep -Seconds 5
} catch {
    Write-StepError "1" "Failed to start installer: $_"
    exit 1
}
Write-StepComplete "1"

# ============================================
# STEP 2: FLASH PLAYER WINDOW HANDLER
# ============================================
Write-StepStart "2" "Flash Player Window Handler"

$step2Complete = $false
$attempt = 0
$maxAttempts = 60

while (-not $step2Complete -and $attempt -lt $maxAttempts) {
    $attempt++
    Write-Log "  [2] Checking for Flash Player... ($attempt/$maxAttempts)"
    
    $windows = New-Object System.Collections.ArrayList
    
    $callback = {
        param($hWnd, $lParam)
        
        if ([WinAPIStep2]::IsWindowVisible($hWnd)) {
            $titleLen = [WinAPIStep2]::GetWindowTextLength($hWnd)
            if ($titleLen -gt 0) {
                $titleSb = New-Object System.Text.StringBuilder ($titleLen + 1)
                [WinAPIStep2]::GetWindowText($hWnd, $titleSb, $titleSb.Capacity) | Out-Null
                $title = $titleSb.ToString()
                
                $classSb = New-Object System.Text.StringBuilder 256
                [WinAPIStep2]::GetClassName($hWnd, $classSb, $classSb.Capacity) | Out-Null
                $class = $classSb.ToString()
                
                $processId = 0
                [WinAPIStep2]::GetWindowThreadProcessId($hWnd, [ref]$processId) | Out-Null
                
                $script:windows.Add(@{
                    Handle = $hWnd
                    Title = $title
                    Class = $class
                    ProcessId = $processId
                }) | Out-Null
            }
        }
        
        return $true
    }
    
    [WinAPIStep2]::EnumWindows($callback, [IntPtr]::Zero) | Out-Null
    
    foreach ($win in $windows) {
        if ($win.Title -eq "Adobe Flash Player 10" -and $win.Class -eq "ShockwaveFlash") {
            Write-Log "[STEP 2] Flash Player detected!" "SUCCESS"
            Write-Log "  Handle: $($win.Handle)"
            
            [WinAPIStep2]::ShowWindow($win.Handle, [WinAPIStep2]::SW_RESTORE) | Out-Null
            [WinAPIStep2]::SetForegroundWindow($win.Handle) | Out-Null
            Start-Sleep -Seconds 2
            
            Write-Log "[STEP 2] Pressing ESC to exit fullscreen..."
            [System.Windows.Forms.SendKeys]::SendWait("{ESC}")
            Start-Sleep -Seconds 2
            
            Write-Log "[STEP 2] Pressing TAB+ENTER to select Install Eaglesoft..."
            [System.Windows.Forms.SendKeys]::SendWait("{TAB}{ENTER}")
            Start-Sleep -Seconds 2
            
            Write-Log "[STEP 2] Minimizing Flash window..."
            [WinAPIStep2]::ShowWindow($win.Handle, [WinAPIStep2]::SW_MINIMIZE) | Out-Null
            
            $step2Complete = $true
            Start-Sleep -Seconds 3
            break
        }
    }
    
    if (-not $step2Complete) {
        Start-Sleep -Seconds 2
    }
}

if (-not $step2Complete) {
    Write-StepError "2" "Flash Player window detection timed out"
    exit 1
}

Write-StepComplete "2"
# ============================================
# STEP 3: PREREQUISITES INSTALLATION (OPTIONAL)
# ============================================
Write-StepStart "3" "Prerequisites Installation (Optional)"

$script:dialogHandle = [IntPtr]::Zero
$script:installButtonHandle = [IntPtr]::Zero
$script:dialogFound = $false

$enumChildCallback = {
    param($hWnd, $lParam)
    
    $text = New-Object System.Text.StringBuilder 256
    [WinAPIStep3]::GetWindowText($hWnd, $text, 256) | Out-Null
    
    $class = New-Object System.Text.StringBuilder 256
    [WinAPIStep3]::GetClassName($hWnd, $class, 256) | Out-Null
    
    if ($class.ToString() -eq "Button" -and $text.ToString() -eq "Install") {
        $script:installButtonHandle = $hWnd
        return $false
    }
    
    return $true
}

$enumWindowsCallback = {
    param($hWnd, $lParam)
    
    if ([WinAPIStep3]::IsWindowVisible($hWnd)) {
        $title = New-Object System.Text.StringBuilder 256
        [WinAPIStep3]::GetWindowText($hWnd, $title, 256) | Out-Null
        
        $class = New-Object System.Text.StringBuilder 256
        [WinAPIStep3]::GetClassName($hWnd, $class, 256) | Out-Null
        
        $processId = 0
        [WinAPIStep3]::GetWindowThreadProcessId($hWnd, [ref]$processId) | Out-Null
        
        if ($title.ToString() -eq "Patterson Eaglesoft - InstallShield Wizard" -and $class.ToString() -eq "#32770") {
            try {
                $proc = Get-Process -Id $processId -ErrorAction SilentlyContinue
                if ($proc -and $proc.ProcessName -eq "setup") {
                    $script:installButtonHandle = [IntPtr]::Zero
                    $enumChildDelegate = [WinAPIStep3+EnumChildProc]$enumChildCallback
                    [WinAPIStep3]::EnumChildWindows($hWnd, $enumChildDelegate, [IntPtr]::Zero) | Out-Null
                    
                    if ($script:installButtonHandle -ne [IntPtr]::Zero) {
                        $script:dialogHandle = $hWnd
                        $script:dialogFound = $true
                        return $false
                    }
                }
            } catch {}
        }
    }
    
    return $true
}
$enumWindowsDelegate = [WinAPIStep3+EnumWindowsProc]$enumWindowsCallback

$maxAttempts = 15
$attemptCount = 0

while ($attemptCount -lt $maxAttempts -and -not $script:dialogFound) {
    $attemptCount++
    Write-Log "  [3] Checking for prerequisites dialog... ($attemptCount/$maxAttempts)"
    [WinAPIStep3]::EnumWindows($enumWindowsDelegate, [IntPtr]::Zero) | Out-Null
    if ($script:dialogFound) { break }
    Start-Sleep -Seconds 2
}
if ($script:dialogFound -and $script:dialogHandle -ne [IntPtr]::Zero -and $script:installButtonHandle -ne [IntPtr]::Zero) {
    Write-Log "[STEP 3] Prerequisites dialog detected!" "SUCCESS"
    
    [WinAPIStep3]::ShowWindow($script:dialogHandle, [WinAPIStep3]::SW_RESTORE) | Out-Null
    [WinAPIStep3]::SetForegroundWindow($script:dialogHandle) | Out-Null
    Start-Sleep -Milliseconds 500
    
    $buttonId = [WinAPIStep3]::GetWindowLong($script:installButtonHandle, [WinAPIStep3]::GWL_ID)
    
    Write-Log "[STEP 3] Clicking Install button..."
    $wParam = [IntPtr]::new(($buttonId -band 0xFFFF) -bor ([WinAPIStep3]::BN_CLICKED -shl 16))
    [WinAPIStep3]::SendMessage($script:dialogHandle, [WinAPIStep3]::WM_COMMAND, $wParam, $script:installButtonHandle) | Out-Null
    Start-Sleep -Milliseconds 200
    [WinAPIStep3]::SendMessage($script:installButtonHandle, [WinAPIStep3]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
    Start-Sleep -Milliseconds 200
    [WinAPIStep3]::PostMessage($script:installButtonHandle, [WinAPIStep3]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
    
    Write-Log "[STEP 3] Waiting for prerequisites installation..."
    
    $closeAttempts = 0
    $maxCloseAttempts = 120
    
    while ($closeAttempts -lt $maxCloseAttempts) {
        $closeAttempts++
        
        $script:dialogFound = $false
        $script:dialogHandle = [IntPtr]::Zero
        $script:installButtonHandle = [IntPtr]::Zero
        [WinAPIStep3]::EnumWindows($enumWindowsDelegate, [IntPtr]::Zero) | Out-Null
        
        if (-not $script:dialogFound) {
            Write-Log "[STEP 3] Prerequisites installation completed!" "SUCCESS"
            break
        }
        
        if ($closeAttempts % 10 -eq 0) {
            Write-Log "  Still installing... ($closeAttempts seconds)"
        }
        
        Start-Sleep -Seconds 2
    }
} else {
    Write-Log "[STEP 3] Prerequisites not required - skipping" "SUCCESS"
}

Write-StepComplete "3"
# ============================================
# STEP 5: OS WARNING DIALOG
# ============================================
Write-StepStart "5" "OS Warning Dialog"

$step5Complete = $false
$attempt = 0
$maxAttempts = 300

while (-not $step5Complete -and $attempt -lt $maxAttempts) {
    $attempt++
    if ($attempt % 10 -eq 0) {
        Write-Log "  [5] Checking for OS warning... ($attempt/$maxAttempts)"
    }
    
    $windows = New-Object System.Collections.ArrayList
    
    $callback = {
        param($hWnd, $lParam)
        
        if ([WinAPI5]::IsWindowVisible($hWnd)) {
            $titleLen = [WinAPI5]::GetWindowTextLength($hWnd)
            if ($titleLen -gt 0) {
                $titleSb = New-Object System.Text.StringBuilder ($titleLen + 1)
                [WinAPI5]::GetWindowText($hWnd, $titleSb, $titleSb.Capacity) | Out-Null
                $title = $titleSb.ToString()
                
                $classSb = New-Object System.Text.StringBuilder 256
                [WinAPI5]::GetClassName($hWnd, $classSb, $classSb.Capacity) | Out-Null
                $class = $classSb.ToString()
                
                $processId = 0
                [WinAPI5]::GetWindowThreadProcessId($hWnd, [ref]$processId) | Out-Null
                
                $script:windows.Add(@{
                    Handle = $hWnd
                    Title = $title
                    Class = $class
                    ProcessId = $processId
                }) | Out-Null
            }
        }
        
        return $true
    }
    
    [WinAPI5]::EnumWindows($callback, [IntPtr]::Zero) | Out-Null
    
    foreach ($win in $windows) {
        if ($win.Title -like "*InstallShield Wizard*" -or $win.Title -like "*Eaglesoft*") {
            $okButton = [WinAPI5]::FindWindowEx($win.Handle, [IntPtr]::Zero, "Button", "OK")
            
            if ($okButton -ne [IntPtr]::Zero -and [WinAPI5]::IsWindowVisible($okButton)) {
                Write-Log "[STEP 5] OS Warning Dialog detected!" "SUCCESS"
                
                [WinAPI5]::SetForegroundWindow($win.Handle) | Out-Null
                Start-Sleep -Seconds 1
                
                Write-Log "[STEP 5] Clicking OK button..."
                [WinAPI5]::SendMessage($okButton, [WinAPI5]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
                
                $step5Complete = $true
                Start-Sleep -Seconds 3
                break
            }
        }
    }
    
    if (-not $step5Complete) {
        Start-Sleep -Seconds 2
    }
}

if (-not $step5Complete) {
    Write-StepError "5" "OS Warning dialog detection timed out"
    exit 1
}

Write-StepComplete "5"
# ============================================
# STEP 7: LICENSE AGREEMENT & KEY ENTRY
# ============================================
Write-StepStart "7" "License Agreement & Key Entry"

$step7Complete = $false
for ($i = 1; $i -le 60; $i++) {
    Write-Log "  [7] Checking... ($i/60)"
    
    $msiProcesses = Get-Process -Name "msiexec" -ErrorAction SilentlyContinue
    
    foreach ($proc in $msiProcesses) {
        if ($proc.MainWindowHandle -ne 0) {
            $hwnd = $proc.MainWindowHandle
            $titleSb = New-Object System.Text.StringBuilder 256
            [WinAPI]::GetWindowText($hwnd, $titleSb, $titleSb.Capacity) | Out-Null
            $title = $titleSb.ToString()
            
            if ($title -like "*InstallShield*" -and $title -like "*Eaglesoft*") {
                
                $acceptButton = [IntPtr]::Zero
                $nextButton = [IntPtr]::Zero
                
                $callback = {
                    param($hChild, $lParam)
                    
                    $textLen = [WinAPI7]::GetWindowTextLength($hChild)
                    if ($textLen -gt 0) {
                        $textSb = New-Object System.Text.StringBuilder ($textLen + 1)
                        [WinAPI7]::GetWindowText($hChild, $textSb, $textSb.Capacity) | Out-Null
                        $text = $textSb.ToString()
                        
                        if ($text -eq "I &accept the terms of the license agreement") {
                            $script:acceptButton = $hChild
                        }
                        if ($text -eq "&Next >") {
                            $script:nextButton = $hChild
                        }
                    }
                    return $true
                }
                
                [WinAPI7]::EnumChildWindows($hwnd, $callback, [IntPtr]::Zero) | Out-Null
                
                if ($acceptButton -ne [IntPtr]::Zero) {
                    Write-Log "[STEP 7] License screen detected!" "SUCCESS"
                    
                    [WinAPI]::SetForegroundWindow($hwnd) | Out-Null
                    Start-Sleep -Seconds 2
                    
                    # Enter license key FIRST
                    Write-Log "[STEP 7] Entering license key..." "STEP" "7"
                    $CleanKey = $LicenseKey -replace '-', ''
                    
                    foreach ($char in $CleanKey.ToCharArray()) {
                        [System.Windows.Forms.SendKeys]::SendWait($char.ToString())
                        Start-Sleep -Milliseconds 100
                    }
                    Start-Sleep -Seconds 2
                    
                    # THEN click 'I accept'
                    Write-Log "[STEP 7] Clicking 'I accept'..." "STEP" "7"
                    [WinAPI7]::SendMessage($acceptButton, [WinAPI7]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
                    Start-Sleep -Seconds 2
                    
                    Write-Log "[STEP 7] Clicking Next..." "STEP" "7"
                    if ($nextButton -ne [IntPtr]::Zero) {
                        [WinAPI7]::SendMessage($nextButton, [WinAPI7]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
                    } else {
                        [System.Windows.Forms.SendKeys]::SendWait("{TAB}{ENTER}")
                    }
                    
                    $step7Complete = $true
                    Start-Sleep -Seconds 5
                    break
                }
            }
        }
    }
    
    if ($step7Complete) { break }
    Start-Sleep -Seconds 2
}

if (-not $step7Complete) {
    Write-StepError "7" "License agreement screen detection timed out"
    exit 1
}

Write-StepComplete "7"
# ============================================
# STEP 8: INSTALLATION TYPE - CLICK INSTALL
# ============================================
Write-StepStart "8" "Installation Type Selection"

$step8Complete = $false
for ($i = 1; $i -le 60; $i++) {
    Write-Log "  [8] Checking... ($i/60)"
    
    $msiProcesses = Get-Process -Name "msiexec" -ErrorAction SilentlyContinue
    
    foreach ($proc in $msiProcesses) {
        if ($proc.MainWindowHandle -ne 0) {
            $hwnd = $proc.MainWindowHandle
            $titleSb = New-Object System.Text.StringBuilder 256
            [WinAPI]::GetWindowText($hwnd, $titleSb, $titleSb.Capacity) | Out-Null
            $title = $titleSb.ToString()
            
            if ($title -like "*InstallShield*" -and $title -like "*Eaglesoft*") {
                
                $installButton = [IntPtr]::Zero
                
                $callback = {
                    param($hChild, $lParam)
                    
                    $textLen = [WinAPI8]::GetWindowTextLength($hChild)
                    if ($textLen -gt 0) {
                        $textSb = New-Object System.Text.StringBuilder ($textLen + 1)
                        [WinAPI8]::GetWindowText($hChild, $textSb, $textSb.Capacity) | Out-Null
                        $text = $textSb.ToString()
                        
                        if ($text -eq "Install") {
                            $script:installButton = $hChild
                        }
                    }
                    return $true
                }
                
                [WinAPI8]::EnumChildWindows($hwnd, $callback, [IntPtr]::Zero) | Out-Null
                
                if ($installButton -ne [IntPtr]::Zero) {
                    Write-Log "[STEP 8] Install button detected!" "SUCCESS"
                    
                    [WinAPI]::SetForegroundWindow($hwnd) | Out-Null
                    Start-Sleep -Seconds 2
                    
                    Write-Log "[STEP 8] Clicking 'Install' button..." "STEP" "8"
                    [WinAPI8]::SendMessage($installButton, [WinAPI8]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
                    
                    $step8Complete = $true
                    Start-Sleep -Seconds 5
                    break
                }
            }
        }
    }
    
    if ($step8Complete) { break }
    Start-Sleep -Seconds 2
}

if (-not $step8Complete) {
    Write-StepError "8" "Install button detection timed out"
    exit 1
}

Write-StepComplete "8"
# ============================================
# STEP 11: COMPLETION SCREEN
# ============================================
Write-StepStart "11" "Waiting for Installation Completion"
Write-Log "Installation in progress. Do not use the mouse or keyboard until it finishes."

$step11Complete = $false
$attempt = 0
$maxAttempts = 1800

while (-not $step11Complete -and $attempt -lt $maxAttempts) {
    $attempt++
    if ($attempt % 30 -eq 0) {
        Write-Log "  [11] Waiting for completion... ($attempt/$maxAttempts)"
    }
    
    $windows = New-Object System.Collections.ArrayList
    
    $enumCallback = {
        param($hWnd, $lParam)
        
        if ([WinAPI11]::IsWindowVisible($hWnd)) {
            $titleLen = [WinAPI11]::GetWindowTextLength($hWnd)
            if ($titleLen -gt 0) {
                $titleSb = New-Object System.Text.StringBuilder ($titleLen + 1)
                [WinAPI11]::GetWindowText($hWnd, $titleSb, $titleSb.Capacity) | Out-Null
                $title = $titleSb.ToString()
                
                $classSb = New-Object System.Text.StringBuilder 256
                [WinAPI11]::GetClassName($hWnd, $classSb, $classSb.Capacity) | Out-Null
                $class = $classSb.ToString()
                
                $processId = 0
                [WinAPI11]::GetWindowThreadProcessId($hWnd, [ref]$processId) | Out-Null
                
                $script:windows.Add(@{
                    Handle = $hWnd
                    Title = $title
                    Class = $class
                    ProcessId = $processId
                }) | Out-Null
            }
        }
        
        return $true
    }
    
    [WinAPI11]::EnumWindows($enumCallback, [IntPtr]::Zero) | Out-Null
    
    foreach ($win in $windows) {
        if ($win.Title -eq "Patterson Eaglesoft - InstallShield Wizard" -and $win.Class -eq "MsiDialogCloseClass") {
            
            # Title+class is ALSO the in-progress window - NOT completion.
            # Real Finish only: visible ENABLED Button &Finish + static
            # "successfully installed Patterson Eaglesoft" + "InstallShield
            # Wizard Completed" . &Modify+Re&pair =
            # maintenance UI: stop loud, no blind clicks.
            $finishButton = [IntPtr]::Zero
            $script:esStatic = ''; $script:esModify = $false; $script:esRepair = $false
            
            $childCallback = {
                param($hChild, $lParam)
                
                if ([WinAPI11]::IsWindowVisible($hChild)) {
                    $textLen = [WinAPI11]::GetWindowTextLength($hChild)
                    if ($textLen -gt 0) {
                        $textSb = New-Object System.Text.StringBuilder ($textLen + 1)
                        [WinAPI11]::GetWindowText($hChild, $textSb, $textSb.Capacity) | Out-Null
                        $text = $textSb.ToString()
                        
                        $cSb = New-Object System.Text.StringBuilder 256
                        [WinAPI11]::GetClassName($hChild, $cSb, $cSb.Capacity) | Out-Null
                        if ($cSb.ToString() -eq "Static") { $script:esStatic += " | " + $text }
                        if ($cSb.ToString() -eq "Button" -and [WinAPI11]::IsWindowEnabled($hChild)) {
                            if ($text -eq "&Finish") { $script:finishButton = $hChild }
                            if ($text -eq "&Modify") { $script:esModify = $true }
                            if ($text -eq "Re&pair") { $script:esRepair = $true }
                        }
                    }
                }
                return $true
            }
            
            [WinAPI11]::EnumChildWindows($win.Handle, $childCallback, [IntPtr]::Zero) | Out-Null
            
            if ($script:esModify -and $script:esRepair) {
                Write-StepError "11" "MAINTENANCE Modify/Repair UI - Eaglesoft already exists; fresh-install automation stops loud, repair/uninstall is a separate approved step"
                exit 1
            }
            if ($finishButton -ne [IntPtr]::Zero -and $script:esStatic -match 'successfully installed Patterson Eaglesoft' -and $script:esStatic -match 'InstallShield Wizard Completed') {
                Write-Log "[STEP 11] Real Finish screen (enabled &Finish + successfully installed + Wizard Completed)" "SUCCESS"
                [WinAPI11]::SetForegroundWindow($win.Handle) | Out-Null
                Start-Sleep -Seconds 1
                
                Write-Log "[STEP 11] Clicking 'Finish' button..." "STEP" "11"
                [WinAPI11]::SendMessage($finishButton, [WinAPI11]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
                
                $step11Complete = $true
                Start-Sleep -Seconds 3
                break
            }
        }
    }
    
    if (-not $step11Complete) {
        Start-Sleep -Seconds 2
    }
}

if (-not $step11Complete) {
    Write-StepError "11" "Installation completion screen detection timed out"
    exit 1
}

Write-StepComplete "11"

# ---------------------------------------------------------------------------
# STEP 12: reboot prompt (optional). Default is NOT to reboot.
# ---------------------------------------------------------------------------
Write-StepStart "12" "Reboot prompt"
$rebootHandled = $false
for ($attempt = 1; $attempt -le 60 -and -not $rebootHandled; $attempt++) {
    $windows = New-Object System.Collections.ArrayList
    $enumCallback = {
        param($hWnd, $lParam)
        if ([WinAPI12]::IsWindowVisible($hWnd)) {
            $titleLen = [WinAPI12]::GetWindowTextLength($hWnd)
            if ($titleLen -gt 0) {
                $titleSb = New-Object System.Text.StringBuilder ($titleLen + 1)
                [WinAPI12]::GetWindowText($hWnd, $titleSb, $titleSb.Capacity) | Out-Null
                $classSb = New-Object System.Text.StringBuilder 256
                [WinAPI12]::GetClassName($hWnd, $classSb, $classSb.Capacity) | Out-Null
                $script:windows.Add(@{ Handle = $hWnd; Title = $titleSb.ToString(); Class = $classSb.ToString() }) | Out-Null
            }
        }
        return $true
    }
    [WinAPI12]::EnumWindows($enumCallback, [IntPtr]::Zero) | Out-Null
    foreach ($win in $windows) {
        if ($win.Title -eq "Patterson Eaglesoft Installer Information" -and $win.Class -eq "MsiDialogNoCloseClass") {
            $script:yesButton = [IntPtr]::Zero; $script:noButton = [IntPtr]::Zero
            $childCallback = {
                param($hChild, $lParam)
                if ([WinAPI12]::IsWindowVisible($hChild)) {
                    $textLen = [WinAPI12]::GetWindowTextLength($hChild)
                    if ($textLen -gt 0) {
                        $textSb = New-Object System.Text.StringBuilder ($textLen + 1)
                        [WinAPI12]::GetWindowText($hChild, $textSb, $textSb.Capacity) | Out-Null
                        if ($textSb.ToString() -eq "&Yes") { $script:yesButton = $hChild }
                        if ($textSb.ToString() -eq "&No")  { $script:noButton  = $hChild }
                    }
                }
                return $true
            }
            [WinAPI12]::EnumChildWindows($win.Handle, $childCallback, [IntPtr]::Zero) | Out-Null
            [WinAPI12]::SetForegroundWindow($win.Handle) | Out-Null
            Start-Sleep -Seconds 1
            if ($RebootAfterInstall -and $script:yesButton -ne [IntPtr]::Zero) {
                Write-Log 'Reboot prompt found. RebootAfterInstall was set, clicking Yes.' 'WARNING'
                [WinAPI12]::SendMessage($script:yesButton, [WinAPI12]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
            } elseif ($script:noButton -ne [IntPtr]::Zero) {
                Write-Log 'Reboot prompt found. Clicking No - reboot the PC yourself when ready.' 'WARNING'
                [WinAPI12]::SendMessage($script:noButton, [WinAPI12]::BM_CLICK, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
            } else {
                Write-Log 'Reboot prompt found but no No button was recognised. Leaving it on screen for you.' 'WARNING'
            }
            $rebootHandled = $true
            break
        }
    }
    if (-not $rebootHandled) { Start-Sleep -Seconds 2 }
}
if (-not $rebootHandled) { Write-Log 'No reboot prompt appeared. That is fine on some installs.' }
Write-StepComplete "12"

# ---------------------------------------------------------------------------
# Read-back. The installer saying "Finish" is not proof on its own, and
# this script does not choose the install type - it accepts the screen the
# installer presents. A workstation must not end up with server services
# or a local database.
# ---------------------------------------------------------------------------
$LicenseKey = $null
$installed = @(Get-ItemProperty $uninstallRoots -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -like 'Patterson Eaglesoft*' })
$serverServices = @(Get-Service -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^(PattersonAppService|SQLANYs_PattersonDBServer|Eaglesoft Messenger Server|Patterson Assistant Service)$' })
$localDb = Test-Path 'C:\Eaglesoft\Data\PattersonPM.db'

if (-not $installed.Count) {
    Write-Log 'Installer finished but Eaglesoft is not in Programs and Features. Treat this install as FAILED and check the installer logs.' 'ERROR'
    Write-Log "Log file: $LogFile"; exit 1
}
Write-Log "Installed: $($installed[0].DisplayName) $($installed[0].DisplayVersion)" 'SUCCESS'
if ($serverServices.Count -or $localDb) {
    Write-Log "WARNING: this looks like a SERVER / single-user install, not a workstation (services: $($serverServices.Name -join ', '); local database: $localDb). Do not put this PC into service. Uninstall and reinstall with the correct install type/license." 'ERROR'
    Write-Log "Log file: $LogFile"; exit 2
}
Write-Log 'Done. Reboot, then do a real Eaglesoft login yourself and confirm it connects to the right server - this script does not configure or test that.' 'SUCCESS'
Write-Log "Log file: $LogFile"
exit 0
