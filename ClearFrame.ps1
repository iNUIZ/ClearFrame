#Requires -Version 5.1
<#
    ClearFrame - açık kaynak, şeffaf Windows oyun optimizasyon aracı (Windows 10 / 11)
    Lisans: MIT  ·  https://github.com/iNUIZ/ClearFrame

    - Gizli ya da şifreli hiçbir kısım yoktur. Ne yaptığını görmek için bu dosyayı okuman yeterli.
    - Hiçbir veri gönderilmez. İnternete yalnızca güncelleme denetimi için bağlanır (GitHub); güncellemeyi
      onaylarsan MSI'ı indirir, SHA256 özetini doğrular ve kurar.
    - Her değişiklik yapılmadan ÖNCE eski değeri %LOCALAPPDATA%\ClearFrame\yedek.json dosyasına kaydedilir;
      tek tek ya da topluca geri alınabilir.
    - Yalnızca etkisi bilinen ayarlar vardır. Etkisiz/riskli olanlar "Hakkında" sayfasında gerekçesiyle listelenir.

    Kurulum: ClearFrame-x.y.z.msi dosyasına çift tıkla; Başlat menüsünden "ClearFrame" ile aç.
             (ya da yönetici PowerShell'de: powershell -ExecutionPolicy Bypass -File .\ClearFrame.ps1)
             Yönetici izni gerekiyorsa uygulama kendini otomatik olarak yeniden başlatıp izin ister.
#>

$AppName    = 'ClearFrame'
$AppVersion = '1.0.0'
$RepoUrl    = 'https://github.com/iNUIZ/ClearFrame'

# ════════════════════════ Yönetici izni ════════════════════════
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Add-Type -AssemblyName PresentationFramework
    if ($PSCommandPath) {
        try {
            Start-Process powershell.exe -Verb RunAs -ErrorAction Stop `
                -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`""
        } catch {
            [void][Windows.MessageBox]::Show("ClearFrame ayarları değiştirebilmek için yönetici izni istiyor.`n`nTekrar açıp izin penceresinde 'Evet'e tıkla.", $AppName, 'OK', 'Information')
        }
    } else {
        Write-Host "ClearFrame'i Başlat menüsündeki kısayoldan ya da yönetici PowerShell'de -File ile çalıştır." -ForegroundColor Yellow
    }
    return
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# Görev çubuğunda "Windows PowerShell" yerine ClearFrame görünsün: işleme kendi uygulama kimliğini ver.
# Aynı kimlik Başlat menüsü kısayolunda da var; böylece simge, ad ve "sabitle" ClearFrame'e ait olur.
try {
    Add-Type -Namespace ClearFrameNative -Name Shell -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("shell32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);
'@
    [void][ClearFrameNative.Shell]::SetCurrentProcessExplicitAppUserModelID('iNUIZ.ClearFrame')
} catch { }

$DataDir   = Join-Path $env:LOCALAPPDATA $AppName
$StateFile = Join-Path $DataDir 'yedek.json'
$LogFile   = Join-Path $DataDir 'islem.log'
if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Path $DataDir -Force | Out-Null }

# Beklenmeyen bir hata olursa sessizce kapanmak yerine kullanıcıya göster
trap {
    $msg = "ClearFrame beklenmeyen bir hatayla karşılaştı:`n`n$($_.Exception.Message)`n`nAyrıntılar: $LogFile"
    try { Add-Content -Path $LogFile -Value "[HATA] $($_ | Out-String)" -Encoding UTF8 } catch { }
    [void][Windows.MessageBox]::Show($msg, $AppName, 'OK', 'Error')
    break
}

# ════════════════════════ Windows sürümü ════════════════════════
$CurVer   = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$OsBuild  = [int]$CurVer.CurrentBuildNumber
$IsWin11  = $OsBuild -ge 22000
$OsName   = "$(if ($IsWin11) { 'Windows 11' } else { 'Windows 10' }) $($CurVer.DisplayVersion)".Trim()

# ════════════════════════ Yedek dosyası ve günlük ════════════════════════
if ((Test-Path $LogFile) -and (Get-Item $LogFile).Length -gt 1MB) {
    Move-Item -LiteralPath $LogFile -Destination (Join-Path $DataDir 'islem.eski.log') -Force
}

$script:StateWarning = $null
function Read-StateFile([string]$Path) {
    $o = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    $st = @{ Registry = @{}; PowerScheme = $null; CreatedScheme = $null; CheckUpdates = $true; GamesEnabled = $false; CustomGames = @() }
    if ($o.Registry) { foreach ($p in $o.Registry.PSObject.Properties) { $st.Registry[$p.Name] = $p.Value } }
    if ($o.PowerScheme)   { $st.PowerScheme   = [string]$o.PowerScheme }
    if ($o.CreatedScheme) { $st.CreatedScheme = [string]$o.CreatedScheme }
    if ($null -ne $o.CheckUpdates) { $st.CheckUpdates = [bool]$o.CheckUpdates }
    if ($null -ne $o.GamesEnabled) { $st.GamesEnabled = [bool]$o.GamesEnabled }
    if ($o.CustomGames) { $st.CustomGames = @($o.CustomGames | ForEach-Object { @{ Name = [string]$_.Name; Exe = [string]$_.Exe } }) }
    return $st
}
function Read-State {
    $empty = @{ Registry = @{}; PowerScheme = $null; CreatedScheme = $null; CheckUpdates = $true; GamesEnabled = $false; CustomGames = @() }
    if (-not (Test-Path $StateFile)) { return $empty }
    try { return (Read-StateFile $StateFile) } catch { }
    # Yedek dosyası bozuk: üstüne yazma, kenara al; önceki sağlam kopyadan dönmeyi dene
    $bad = Join-Path $DataDir ('yedek.bozuk-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date))
    Move-Item -LiteralPath $StateFile -Destination $bad -Force
    if (Test-Path "$StateFile.bak") {
        try {
            $st = Read-StateFile "$StateFile.bak"
            $script:StateWarning = 'Yedek dosyası bozuk bulundu; bir önceki sağlam kopyadan geri yüklendi.'
            return $st
        } catch { }
    }
    $script:StateWarning = "Yedek dosyası bozuk bulundu ve kenara alındı ($bad). Önceki değişiklikler buradan geri alınamayabilir; Windows Sistem Geri Yükleme'yi kullanabilirsin."
    return $empty
}
function Save-State {
    # Önce geçici dosyaya yaz, sonra yerine taşı: yazarken elektrik kesilse bile eski yedek bozulmaz
    $json = $State | ConvertTo-Json -Depth 6
    $tmp = "$StateFile.tmp"
    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding($false)))
    if (Test-Path $StateFile) { Copy-Item -LiteralPath $StateFile -Destination "$StateFile.bak" -Force }
    Move-Item -LiteralPath $tmp -Destination $StateFile -Force
}
$State = Read-State

$script:LogBox = $null
$script:StatusEl = $null
function Log([string]$Message) {
    $line = '[{0:dd.MM HH:mm:ss}] {1}' -f (Get-Date), $Message
    try { Add-Content -Path $LogFile -Value $line -Encoding UTF8 } catch { }
    if ($script:LogBox) { $script:LogBox.AppendText($line + "`r`n"); $script:LogBox.ScrollToEnd() }
    if ($script:StatusEl) { $script:StatusEl.Text = $Message }
}

# ════════════════════════ Kayıt defteri: yedekle / yaz / geri al ════════════════════════
function Get-RegValue([string]$Path, [string]$Name) {
    try { return (Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop).$Name } catch { return $null }
}

function Backup-Reg([string]$Path, [string]$Name) {
    $key = "$Path|$Name"
    if ($State.Registry.ContainsKey($key)) { return }      # orijinal değer korunur, üstüne yazılmaz
    $rec = @{ Exists = $false; Kind = $null; Value = $null }
    if (Test-Path $Path) {
        $item = Get-Item -Path $Path
        if ($item.GetValueNames() -contains $Name) {
            $rec.Exists = $true
            $rec.Kind   = $item.GetValueKind($Name).ToString()
            $rec.Value  = $item.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
        }
    }
    $State.Registry[$key] = $rec
    Save-State                                             # yedek, değişiklikten ÖNCE diske yazılır
}

function Set-Reg([string]$Path, [string]$Name, [string]$Type, $Value) {
    Backup-Reg $Path $Name
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -PropertyType $Type -Value $Value -Force | Out-Null
}

function Restore-Reg([string]$Key, $Rec) {
    $i = $Key.LastIndexOf('|')
    $Path = $Key.Substring(0, $i); $Name = $Key.Substring($i + 1)
    if ($Rec.Exists) {
        $val = $Rec.Value
        switch ($Rec.Kind) {
            'Binary'      { $val = [byte[]]@($val) }
            'MultiString' { $val = [string[]]@($val) }
            'QWord'       { $val = [long]$val }
        }
        if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
        New-ItemProperty -Path $Path -Name $Name -PropertyType $Rec.Kind -Value $val -Force | Out-Null
    } elseif (Test-Path $Path) {
        Remove-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue   # önceden yoktu: sil
    }
}

# ════════════════════════ Güç planı ════════════════════════
$UltimateTemplate = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
$HighPerf         = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$GuidRx           = '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})'

function Get-ActiveScheme {
    $o = (powercfg /getactivescheme) -join ' '
    if ($o -match $GuidRx) { return $Matches[1] }
    return $null
}
function Get-ActiveSchemeName {
    return (((powercfg /getactivescheme) -join ' ') -replace '^.*\(', '' -replace '\)\s*$', '').Trim()
}
function Test-SchemeExists([string]$Guid) {
    if (-not $Guid) { return $false }
    return ((powercfg /list) -join ' ') -match [regex]::Escape($Guid)
}
function Test-PerfPlan {
    $g = Get-ActiveScheme
    if ($g -and ($g -eq $State.CreatedScheme -or $g -eq $HighPerf -or $g -eq $UltimateTemplate)) { return $true }
    return (Get-ActiveSchemeName) -match 'Nihai|Ultimate|Yüksek Performans|High performance'
}

# ════════════════════════ Geri yükleme noktası ════════════════════════
function New-RestorePoint {
    Set-Busy $true 'Windows geri yükleme noktası oluşturuluyor (yarım dakika sürebilir)...'
    try {
        $w = $null
        Checkpoint-Computer -Description $AppName -RestorePointType MODIFY_SETTINGS -ErrorAction Stop `
            -WarningAction SilentlyContinue -WarningVariable w
        if ($w) { Log 'Windows son 24 saatte zaten bir geri yükleme noktası açmış; yenisi açılmadı. ClearFrame yedeği yine tutuluyor.' }
        else    { Log 'Geri yükleme noktası oluşturuldu.' }
    } catch {
        Log 'Geri yükleme noktası açılamadı (Sistem Koruması kapalı olabilir). ClearFrame yedeği yine tutuluyor.'
    }
}

# ════════════════════════ Ayarlar ════════════════════════
# Etki etiketleri bilerek temkinli yazıldı. Renk: blue = belirgin olabilir, gray = küçük, amber = sisteme göre değişir.
$Tweaks = @(
    @{
        Id = 'guc'; Oneri = $true; Etki = 'Küçük–orta etki'; Renk = 'blue'
        Ad = 'Nihai Performans güç planı'
        Aciklama = 'İşlemcinin uykuya geçmesini engeller; ani FPS düşüşlerini azaltır.'
        Teknik = "powercfg /duplicatescheme $UltimateTemplate`npowercfg /setactive <oluşan plan>`nGeri alınca: önceki plan etkinleşir, oluşturulan plan silinir."
        Uygula = {
            if (-not $State.PowerScheme) { $State.PowerScheme = Get-ActiveScheme; Save-State }
            $guid = $null
            if (Test-SchemeExists $State.CreatedScheme) { $guid = $State.CreatedScheme }
            else {
                $o = (powercfg /duplicatescheme $UltimateTemplate) -join ' '
                if ($o -match $GuidRx -and $Matches[1] -ne $UltimateTemplate) { $guid = $Matches[1]; $State.CreatedScheme = $guid; Save-State }
            }
            if (-not $guid) { $guid = $HighPerf; Log 'Nihai Performans bu Windows sürümünde yok, Yüksek Performans deneniyor.' }
            powercfg /setactive $guid | Out-Null
            if ((Get-ActiveScheme) -ne $guid) { throw 'Windows güç planının değiştirilmesine izin vermedi (bazı dizüstü ve OEM sistemlerde kilitlidir).' }
        }
        GeriAl = {
            if (-not $State.PowerScheme) { return $false }
            powercfg /setactive $State.PowerScheme | Out-Null
            if ((Get-ActiveScheme) -ne $State.PowerScheme) { throw 'Önceki güç planına dönülemedi.' }
            if (Test-SchemeExists $State.CreatedScheme) { powercfg /delete $State.CreatedScheme | Out-Null }
            $State.PowerScheme = $null; $State.CreatedScheme = $null
            return $true
        }
        Yedekli = { [bool]$State.PowerScheme }
        Kontrol = { Test-PerfPlan }
    },
    @{
        Id = 'dvr'; Oneri = $true; Etki = 'Küçük–orta etki'; Renk = 'blue'
        Ad = 'Game Bar arka plan kaydını kapat'
        Aciklama = 'Oyun sırasında arka planda kaydı kapatır. Game Bar ile kayıt alıyorsan açma.'
        Reg = @(
            @{ P = 'HKCU:\System\GameConfigStore'; N = 'GameDVR_Enabled'; T = 'DWord'; V = 0 },
            @{ P = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'; N = 'AppCaptureEnabled'; T = 'DWord'; V = 0 },
            @{ P = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR'; N = 'AllowGameDVR'; T = 'DWord'; V = 0 }
        )
        Kontrol = { "$(Get-RegValue 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled')" -eq '0' }
    },
    @{
        Id = 'oyunmodu'; Oneri = $true; Etki = 'Küçük etki'; Renk = 'gray'
        Ad = 'Oyun Modu'
        Aciklama = 'Oyun açıkken güncellemeleri ve arka plan işlerini geri plana atar.'
        Reg = @(
            @{ P = 'HKCU:\Software\Microsoft\GameBar'; N = 'AutoGameModeEnabled'; T = 'DWord'; V = 1 },
            @{ P = 'HKCU:\Software\Microsoft\GameBar'; N = 'AllowAutoGameMode'; T = 'DWord'; V = 1 }
        )
        Kontrol = { "$(Get-RegValue 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled')" -ne '0' }
    },
    @{
        Id = 'hags'; Oneri = $false; Etki = 'Sisteme göre'; Renk = 'amber'; Restart = $true
        Uyari = 'Bazı oyunlarda takılma yapabilir.'
        Ad = 'Donanım hızlandırmalı GPU zamanlaması'
        Aciklama = 'Yeni kartlarda gecikmeyi azaltabilir. Dene; kötüleşirse kapat.'
        Reg = @( @{ P = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; N = 'HwSchMode'; T = 'DWord'; V = 2 } )
    },
    @{
        Id = 'fare'; Oneri = $false; Etki = 'Nişan tutarlılığı'; Renk = 'gray'; Relogin = $true
        Uyari = 'Fare hissi değişir, alışman gerekebilir.'
        Ad = 'Fare hızlandırmasını kapat'
        Aciklama = 'Nişanı tutarlı yapar. FPS''i değiştirmez.'
        Reg = @(
            @{ P = 'HKCU:\Control Panel\Mouse'; N = 'MouseSpeed';      T = 'String'; V = '0' },
            @{ P = 'HKCU:\Control Panel\Mouse'; N = 'MouseThreshold1'; T = 'String'; V = '0' },
            @{ P = 'HKCU:\Control Panel\Mouse'; N = 'MouseThreshold2'; T = 'String'; V = '0' }
        )
    },
    @{
        Id = 'arkaplan'; Oneri = $false; Etki = 'Küçük etki'; Renk = 'gray'; Win10Only = $true
        Uyari = 'Posta gibi uygulamaların bildirimleri gecikebilir.'
        Ad = 'Arka plan uygulamalarını kapat'
        Aciklama = 'Mağaza uygulamalarının arka planda çalışmasını engeller.'
        Reg = @( @{ P = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications'; N = 'GlobalUserDisabled'; T = 'DWord'; V = 1 } )
    },
    @{
        Id = 'teslimat'; Oneri = $true; Etki = 'İnternet'; Renk = 'blue'
        Ad = 'Güncelleme paylaşımını kapat'
        Aciklama = 'Windows güncellemelerini başka bilgisayarlara göndermeyi durdurur; internetin boşa gitmez.'
        Reg = @( @{ P = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'; N = 'DODownloadMode'; T = 'DWord'; V = 0 } )
    },
    @{
        Id = 'pencereli'; Oneri = $true; Etki = 'Küçük–orta etki'; Renk = 'blue'; Win11Only = $true
        Ad = 'Pencereli oyunlar için iyileştirme'
        Aciklama = 'Pencereli ve kenarlıksız modda oynanan oyunlarda gecikmeyi azaltır.'
        Reg = @( @{ P = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'; N = 'DirectXUserGlobalSettings'; T = 'String'; V = 'SwapEffectUpgradeEnable=1;' } )
        Kontrol = { "$(Get-RegValue 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' 'DirectXUserGlobalSettings')" -match 'SwapEffectUpgradeEnable=1' }
    }
)
$Tweaks = @($Tweaks | Where-Object { -not ($_.Win10Only -and $IsWin11) -and -not ($_.Win11Only -and -not $IsWin11) })

$KeyOwner = @{}
foreach ($t in $Tweaks) { if ($t.Reg) { foreach ($v in $t.Reg) { $KeyOwner["$($v.P)|$($v.N)"] = $t.Ad } } }

function Get-TechText($t) {
    if ($t.Teknik) { return $t.Teknik }
    $lines = foreach ($v in $t.Reg) { "$($v.P)\$($v.N) = $($v.V)  ($($v.T))" }
    return (($lines -join "`n") + "`nGeri alınca: her değer ClearFrame'in kaydettiği önceki haline döner (önceden yoksa silinir).")
}
function Test-Tweak($t) {
    if ($t.Kontrol) { return [bool](& $t.Kontrol) }
    foreach ($v in $t.Reg) { if ("$(Get-RegValue $v.P $v.N)" -ne "$($v.V)") { return $false } }
    return $true
}
function Test-HasBackup($t) {
    if ($t.Yedekli) { return [bool](& $t.Yedekli) }
    foreach ($v in $t.Reg) { if ($State.Registry.ContainsKey("$($v.P)|$($v.N)")) { return $true } }
    return $false
}
function Invoke-TweakApply($t) {
    if ($t.Reg)    { foreach ($v in $t.Reg) { Set-Reg $v.P $v.N $v.T $v.V } }
    if ($t.Uygula) { & $t.Uygula }
}
function Invoke-TweakUndo($t) {
    if ($t.GeriAl) { $r = [bool](& $t.GeriAl); Save-State; return $r }
    $any = $false
    foreach ($v in $t.Reg) {
        $k = "$($v.P)|$($v.N)"
        if ($State.Registry.ContainsKey($k)) { Restore-Reg $k $State.Registry[$k]; $State.Registry.Remove($k); Save-State; $any = $true }
    }
    return $any
}

# ════════════════════════ Ekran: gerçek en yüksek yenileme hızı ════════════════════════
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class CfDisplay {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion; public short dmDriverVersion; public short dmSize; public short dmDriverExtra;
        public int dmFields; public int dmPositionX; public int dmPositionY; public int dmDisplayOrientation; public int dmDisplayFixedOutput;
        public short dmColor; public short dmDuplex; public short dmYResolution; public short dmTTOption; public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels; public int dmBitsPerPel; public int dmPelsWidth; public int dmPelsHeight;
        public int dmDisplayFlags; public int dmDisplayFrequency; public int dmICMMethod; public int dmICMIntent;
        public int dmMediaType; public int dmDitherType; public int dmReserved1; public int dmReserved2;
        public int dmPanningWidth; public int dmPanningHeight;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);
    // Ana ekran: { genişlik, yükseklik, şu anki Hz, bu çözünürlükte desteklenen en yüksek Hz }
    public static int[] Get() {
        DEVMODE cur = new DEVMODE(); cur.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        if (!EnumDisplaySettings(null, -1, ref cur)) return null;
        int max = cur.dmDisplayFrequency;
        for (int i = 0; ; i++) {
            DEVMODE m = new DEVMODE(); m.dmSize = cur.dmSize;
            if (!EnumDisplaySettings(null, i, ref m)) break;
            if (m.dmPelsWidth == cur.dmPelsWidth && m.dmPelsHeight == cur.dmPelsHeight && m.dmDisplayFrequency > max) max = m.dmDisplayFrequency;
        }
        return new int[] { cur.dmPelsWidth, cur.dmPelsHeight, cur.dmDisplayFrequency, max };
    }
}
'@ -ErrorAction Stop
} catch { }

# ════════════════════════ Oyun algılama (sadece okur) ════════════════════════
$GameDefs = @(
    @{ Name = 'Counter-Strike 2'; Kisa = 'CS2'; Renk = '#E89B2D'; Steam = 730
       Tips = @('Video ayarlarında NVIDIA Reflex''i "Açık + Boost" yap (GeForce kartlarda gecikmeyi düşürür).',
                'Görüntü modunu "Tam ekran" seç; pencereli modda bazı sistemlerde gecikme artar.',
                'En çok FPS yiyen ayarlar gölge kalitesi ve ortam perdelemedir (ambient occlusion); önce bunları düşür.') },
    @{ Name = 'VALORANT'; Kisa = 'VAL'; Renk = '#FF4655'; Uninstall = '^VALORANT$'
       Tips = @('Ayarlar > Video > Grafik Kalitesi: NVIDIA Reflex''i "Açık + Boost" yap.',
                '"Çok iş parçacıklı görüntü işleme" açık kalsın; çoğu işlemcide FPS''i artırır.',
                'Windows 11''de Vanguard için TPM 2.0 ve Secure Boot açık olmalı; bunları kapatma.') },
    @{ Name = 'League of Legends'; Kisa = 'LoL'; Renk = '#C89B3C'; Uninstall = '^League of Legends$'
       Tips = @('Oyun hafiftir; düşük FPS genelde arka plan programlarından ya da güç planından gelir. Genel bakıştaki önerileri uygula.',
                'Video ayarlarında kare hızı sınırını en az monitörünün Hz değeri kadar yap.') },
    @{ Name = 'Fortnite'; Kisa = 'FN'; Renk = '#4FA3FF'; Epic = 'Fortnite'; Launch = 'com.epicgames.launcher://apps/Fortnite?action=launch&silent=true'
       Tips = @('Ayarlar > Görüntü > Görüntü İşleme Modu: zayıf ekran kartlarında "Performans" modu FPS''i ciddi artırır.',
                'NVIDIA Reflex Düşük Gecikme''yi "Açık + Boost" yap.') },
    @{ Name = 'Apex Legends'; Kisa = 'APEX'; Renk = '#DA292A'; Steam = 1172470
       Tips = @('Video ayarlarında NVIDIA Reflex''i "Açık + Boost" yap.',
                'Doku akış bütçesini ekran kartının VRAM''ine uygun seç; fazlası takılma yapar.') },
    @{ Name = 'Dota 2'; Kisa = 'DOTA'; Renk = '#B8352B'; Steam = 570
       Tips = @('Görüntü modu olarak "Tam ekran" seç.',
                'Gölgeler ve çözünürlük ölçeği en çok FPS etkileyen ayarlardır.') }
)

function Get-SteamLibraries {
    $root = Get-RegValue 'HKCU:\Software\Valve\Steam' 'SteamPath'
    if (-not $root) { return @() }
    $root = $root -replace '/', '\'
    $libs = @($root)
    $vdf = Join-Path $root 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        foreach ($m in [regex]::Matches((Get-Content -LiteralPath $vdf -Raw), '"path"\s+"([^"]+)"')) {
            $libs += ($m.Groups[1].Value -replace '\\\\', '\')
        }
    }
    return @($libs | Select-Object -Unique)
}
function Find-SteamGame($Libs, [int]$AppId) {
    foreach ($l in $Libs) {
        $acf = Join-Path $l "steamapps\appmanifest_$AppId.acf"
        if (Test-Path -LiteralPath $acf) {
            $dir = ([regex]::Match((Get-Content -LiteralPath $acf -Raw), '"installdir"\s+"([^"]+)"')).Groups[1].Value
            return (Join-Path $l "steamapps\common\$dir")
        }
    }
    return $null
}
function Find-UninstallGame([string]$Pattern) {
    $roots = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
               'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
               'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*')
    foreach ($r in $roots) {
        $hit = Get-ItemProperty -Path $r -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match $Pattern } | Select-Object -First 1
        if ($hit) { return @{ Path = "$($hit.InstallLocation)" } }
    }
    return $null
}
function Find-EpicGame([string]$Name) {
    $dir = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    foreach ($f in Get-ChildItem -LiteralPath $dir -Filter *.item -ErrorAction SilentlyContinue) {
        try {
            $j = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json
            if ($j.DisplayName -eq $Name) { return "$($j.InstallLocation)" }
        } catch { }
    }
    return $null
}
$script:MediaCache = @{}
function Get-MediaType([string]$Path) {
    if (-not $Path -or $Path.Length -lt 2 -or $Path[1] -ne ':') { return 'Bilinmiyor' }
    $letter = $Path.Substring(0, 1).ToUpper()
    if ($script:MediaCache.ContainsKey($letter)) { return $script:MediaCache[$letter] }
    $r = 'Bilinmiyor'
    try {
        $part = Get-Partition -DriveLetter $letter -ErrorAction Stop | Select-Object -First 1
        $pd = Get-PhysicalDisk -ErrorAction Stop | Where-Object { $_.DeviceId -eq "$($part.DiskNumber)" } | Select-Object -First 1
        if ("$($pd.MediaType)" -in @('SSD', 'HDD')) { $r = "$($pd.MediaType)" }
    } catch { }
    $script:MediaCache[$letter] = $r
    return $r
}
# Kullanıcının elle eklediği oyun (exe yolu ile)
function New-CustomGame($cg) {
    $dir = Split-Path -Parent $cg.Exe
    $ok  = Test-Path -LiteralPath $cg.Exe
    $words = @($cg.Name -split '\s+' | Where-Object { $_ })
    $abbr = if ($words.Count -ge 2) { ($words[0..([math]::Min(2, $words.Count) - 1)] | ForEach-Object { $_.Substring(0, 1) }) -join '' } else { $cg.Name.Substring(0, [math]::Min(3, $cg.Name.Length)) }
    $def = @{ Name = $cg.Name; Kisa = $abbr.ToUpper(); Renk = '#6A4CE0'; Tips = @(); Custom = $true; Exe = $cg.Exe }
    return @{ Def = $def; Installed = $true; Path = $dir; Launch = $(if ($ok) { $cg.Exe } else { $null }); Media = $(if ($ok) { Get-MediaType $dir } else { $null }) }
}
function Get-Games {
    $libs = Get-SteamLibraries
    $found = @()
    foreach ($g in $GameDefs) {
        $path = $null; $ok = $false; $launch = $g.Launch
        if ($g.Steam) {
            $path = Find-SteamGame $libs $g.Steam
            if ($path) { $ok = $true; $launch = "steam://rungameid/$($g.Steam)" }
        } elseif ($g.Uninstall) {
            $u = Find-UninstallGame $g.Uninstall
            if ($u) { $ok = $true; $path = $u.Path }
        } elseif ($g.Epic) {
            $path = Find-EpicGame $g.Epic
            if ($path) { $ok = $true }
        }
        $found += @{ Def = $g; Installed = $ok; Path = $path; Launch = $(if ($ok) { $launch } else { $null }); Media = $(if ($ok) { Get-MediaType $path } else { $null }) }
    }
    foreach ($cg in @($State.CustomGames)) { if ($cg -and $cg.Exe) { $found += New-CustomGame $cg } }
    return $found
}

# ════════════════════════ Sistem taraması (sadece okur) ════════════════════════
function Get-SystemInfo {
    $s = @{}
    try {
        $p = Get-CimInstance Win32_Processor | Select-Object -First 1
        $s.Cpu = ($p.Name -replace '\s+', ' ').Trim()
        $s.CpuSub = "$($p.NumberOfCores) çekirdek · $($p.NumberOfLogicalProcessors) iş parçacığı"
    } catch { $s.Cpu = 'Okunamadı' }
    try {
        $gpus = @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -notmatch 'Virtual|Parsec|Remote|Indirect|Citrix|Meta|Dummy|Basic Render' })
        $rank = {
            param($n)
            if ($n -match 'NVIDIA|GeForce|Radeon RX|Radeon Pro') { 3 }
            elseif ($n -match '\bArc\b') { 2 }
            elseif ($n -match 'AMD|Radeon') { 1 } else { 0 }
        }
        $g = $gpus | Sort-Object @{ Expression = { & $rank $_.Name }; Descending = $true }, @{ Expression = { [long]$_.AdapterRAM }; Descending = $true } | Select-Object -First 1
        $s.Gpu = $g.Name; $s.GpuDriver = $g.DriverVersion; $s.GpuDate = $g.DriverDate
        $s.GpuAll = (($gpus | ForEach-Object { $_.Name }) -join ' + ')
        $act = $gpus | Where-Object { $_.CurrentRefreshRate } | Sort-Object CurrentRefreshRate -Descending | Select-Object -First 1
        if ($act) { $s.Hz = [int]$act.CurrentRefreshRate; $s.Res = "$($act.CurrentHorizontalResolution) × $($act.CurrentVerticalResolution)" }
    } catch { }
    try {
        $d = [CfDisplay]::Get()
        if ($d) { $s.Res = "$($d[0]) × $($d[1])"; $s.Hz = $d[2]; $s.HzMax = $d[3] }
    } catch { }
    try {
        $m = @(Get-CimInstance Win32_PhysicalMemory)
        $s.RamGB    = [math]::Round((($m | Measure-Object Capacity -Sum).Sum) / 1GB)
        $s.RamCount = $m.Count
        $s.RamSpeed = [int](($m | Select-Object -First 1).ConfiguredClockSpeed)
        $s.RamDdr5  = (($m | Select-Object -First 1).SMBIOSMemoryType -eq 34)
    } catch { }
    try {
        $ch = @((Get-CimInstance Win32_SystemEnclosure | Select-Object -First 1).ChassisTypes)
        $s.Laptop = [bool]($ch | Where-Object { $_ -in @(8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32) })
    } catch { $s.Laptop = $false }
    $s.PlanName = Get-ActiveSchemeName
    $s.PlanPerf = Test-PerfPlan
    try {
        $c = Get-PSDrive -Name C -ErrorAction Stop
        $s.DiskFree = [math]::Round($c.Free / 1GB); $s.DiskTotal = [math]::Round(($c.Free + $c.Used) / 1GB)
    } catch { }
    try { $s.Startup = @(Get-CimInstance Win32_StartupCommand -ErrorAction Stop | Select-Object -ExpandProperty Name -Unique) } catch { $s.Startup = @() }
    $s.Hvci = ("$(Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Enabled')" -eq '1')
    try {
        $o = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | Select-Object -First 1 | Invoke-CimMethod -MethodName GetOwner
        if ($o.User -and $o.User -ne $env:USERNAME) { $s.OtherUser = $o.User }
    } catch { }
    $s.Games = @()
    if ($State.GamesEnabled) { try { $s.Games = @(Get-Games) } catch { } }
    return $s
}

# Skor ağırlıkları (Hakkında sayfasında da aynen gösterilir)
$Weights = [ordered]@{
    'Ekran kartı sürücüsü yüklü değil' = 30
    'Ekran, desteklediğinden düşük Hz''de' = 10
    'RAM varsayılan hızda olabilir (masaüstü)' = 10
    'RAM tek kanal (masaüstü)' = 10
    'Güç planı performans odaklı değil' = 10
    'Game Bar arka plan kaydı açık' = 10
    'Oyun HDD''de kurulu' = 8
    'Ekran kartı sürücüsü 6 aydan eski' = 5
    'C: diskinde 20 GB''tan az yer' = 5
    'Açılışta 8''den fazla program' = 5
    'Oyun Modu kapalı' = 3
}

function Get-Findings($s) {
    $f = New-Object System.Collections.ArrayList
    function Add-F($sev, $title, $text, $pen, $fix, $fixText) {
        [void]$f.Add(@{ Sev = $sev; Title = $title; Text = $text; Pen = $pen; Fix = $fix; FixText = $fixText })
    }

    if ($s.OtherUser) {
        Add-F 'bad' 'Farklı bir yönetici hesabıyla çalışıyor' "Oturum '$($s.OtherUser)', ClearFrame '$env:USERNAME' hesabında. Bazı ayarlar yanlış hesaba uygulanır." 0 $null $null
    }

    # Ekran kartı sürücüsü
    if ($s.Gpu -match 'Microsoft Basic') {
        Add-F 'bad' 'Ekran kartı sürücüsü yüklü değil' 'Oyunlar ekran kartını tam güçle kullanamaz.' 30 'driver' 'Sürücüyü indir'
    } elseif ($s.GpuDate -and $s.GpuDate -lt (Get-Date).AddMonths(-6)) {
        Add-F 'warn' 'Ekran kartı sürücüsü 6 aydan eski' ("Sürücü tarihi {0:dd.MM.yyyy}." -f $s.GpuDate) 5 'driver' 'Sürücü sayfası'
    } elseif ($s.Gpu) { Add-F 'good' 'Ekran kartı sürücüsü güncel' "$($s.Gpu) · $($s.GpuDriver)" 0 $null $null }

    # Ekran yenileme hızı (gerçek desteklenen en yüksek değerle karşılaştırılır)
    if ($s.Hz -and $s.HzMax -and $s.Hz -lt $s.HzMax) {
        Add-F 'warn' "Ekran $($s.Hz) Hz'de, $($s.HzMax) Hz destekliyor" 'En yüksek değeri seç.' 10 'display' 'Ayarları aç'
    } elseif ($s.Hz) { Add-F 'good' 'Ekran en yüksek yenileme hızında' "$($s.Hz) Hz" 0 $null $null }

    # RAM (dizüstülerde bellek çoğu zaman lehimlidir ve XMP yoktur: bu kontroller atlanır)
    if (-not $s.Laptop) {
        if ($s.RamSpeed) {
            $limit = if ($s.RamDdr5) { 4800 } else { 2666 }
            if ($s.RamSpeed -le $limit) {
                Add-F 'warn' 'RAM varsayılan hızda olabilir' "$($s.RamSpeed) MT/s. RAM'in daha hızlıysa BIOS'ta XMP/EXPO'yu aç." 10 $null $null
            } else { Add-F 'good' 'RAM hızı iyi' "$($s.RamSpeed) MT/s" 0 $null $null }
        }
        if ($s.RamCount -eq 1) {
            Add-F 'warn' 'RAM tek kanal çalışıyor' 'İkinci bir modül eklemek belirgin fark yaratır.' 10 $null $null
        } elseif ($s.RamCount -ge 2) { Add-F 'good' 'RAM çok kanallı' "$($s.RamCount) modül takılı" 0 $null $null }
    }

    # Güç planı, Game DVR, Oyun Modu
    if (-not $s.PlanPerf) {
        Add-F 'warn' 'Güç planı performans odaklı değil' "Etkin plan: $($s.PlanName)" 10 'guc' 'Düzelt'
    } else { Add-F 'good' 'Güç planı performans odaklı' $s.PlanName 0 $null $null }
    if ("$(Get-RegValue 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled')" -ne '0') {
        Add-F 'warn' 'Game Bar arka plan kaydı açık' 'Arka planda kaynak harcıyor.' 10 'dvr' 'Kapat'
    } else { Add-F 'good' 'Game Bar arka plan kaydı kapalı' 'Arka planda kayıt yapılmıyor.' 0 $null $null }
    if ("$(Get-RegValue 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled')" -eq '0') {
        Add-F 'warn' 'Oyun Modu kapalı' 'Açılması önerilir.' 3 'oyunmodu' 'Aç'
    }

    # Oyunlar HDD'de mi?
    $hdd = @($s.Games | Where-Object { $_.Installed -and $_.Media -eq 'HDD' })
    if ($hdd.Count) {
        Add-F 'warn' 'Oyun HDD''de kurulu' ("Şu oyunlar mekanik diskte: " + (($hdd | ForEach-Object { $_.Def.Name }) -join ', ') + ". SSD'ye taşımak takılmaları azaltır.") 8 'games' 'Oyunlara bak'
    }

    # Disk ve başlangıç
    if ($null -ne $s.DiskFree -and $s.DiskFree -lt 20) {
        Add-F 'warn' 'C: diskinde yer az' "$($s.DiskFree) GB boş." 5 'temp' 'Temizle'
    }
    if ($s.Startup.Count -gt 8) {
        Add-F 'warn' 'Açılışta çok program çalışıyor' "$($s.Startup.Count) program Windows ile açılıyor: $(($s.Startup | Select-Object -First 6) -join ', ')..." 5 'startup' 'Yönet'
    }

    # Bilgi amaçlı (skoru etkilemez)
    if ($s.Hvci) {
        Add-F 'info' 'Bellek Bütünlüğü açık' 'Güvenlik özelliği; kapatmanı önermiyoruz.' 0 'coreiso' 'Ayarı göster'
    }
    if (-not $IsWin11) {
        Add-F 'info' 'Windows 10 kullanıyorsun' 'Desteği Ekim 2025''te bitti; FPS''i etkilemez.' 0 $null $null
    }
    if ($s.Laptop) {
        Add-F 'info' 'Dizüstü bilgisayar algılandı' 'Oynarken prize takılı tut.' 0 $null $null
    }
    return $f
}

# ════════════════════════ Arayüz ════════════════════════
$NS = 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'

$xamlText = @'
<Window __NS__ Title="ClearFrame" Width="1180" Height="780" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" ResizeMode="CanMinimize" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <SolidColorBrush x:Key="Bg"     Color="#0E1015"/>
    <SolidColorBrush x:Key="Panel"  Color="#13161D"/>
    <SolidColorBrush x:Key="Card"   Color="#191D27"/>
    <SolidColorBrush x:Key="Line"   Color="#252A36"/>
    <SolidColorBrush x:Key="Text"   Color="#F1F3F7"/>
    <SolidColorBrush x:Key="Sub"    Color="#A3ABBC"/>
    <SolidColorBrush x:Key="Muted"  Color="#7D8597"/>
    <SolidColorBrush x:Key="Accent" Color="#7C5CFF"/>
    <SolidColorBrush x:Key="Good"   Color="#3DD68C"/>
    <SolidColorBrush x:Key="Warn"   Color="#FFB547"/>
    <SolidColorBrush x:Key="Bad"    Color="#FF5C6C"/>

    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#F1F3F7"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Margin" Value="0,28,0,12"/>
    </Style>

    <Style x:Key="BtnPrimary" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="#7C5CFF"/>
      <Setter Property="BorderBrush" Value="#7C5CFF"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Padding" Value="18,10"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.86"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.72"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#C9BCFF"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="BtnSecondary" TargetType="Button" BasedOn="{StaticResource BtnPrimary}">
      <Setter Property="Background" Value="#202533"/>
      <Setter Property="BorderBrush" Value="#2E3443"/>
      <Setter Property="Foreground" Value="#E3E6EC"/>
      <Setter Property="FontWeight" Value="Normal"/>
    </Style>
    <Style x:Key="BtnDanger" TargetType="Button" BasedOn="{StaticResource BtnPrimary}">
      <Setter Property="Background" Value="#3A1A22"/>
      <Setter Property="BorderBrush" Value="#5E2532"/>
      <Setter Property="Foreground" Value="#FF8A95"/>
    </Style>
    <Style x:Key="BtnLink" TargetType="Button">
      <Setter Property="Foreground" Value="#A893FF"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="Transparent" Padding="0,2"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.75"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="BtnChrome" TargetType="Button">
      <Setter Property="Foreground" Value="#A3ABBC"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
      <Setter Property="FontSize" Value="10"/>
      <Setter Property="Width" Value="44"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="8">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#232838"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="BtnClose" TargetType="Button" BasedOn="{StaticResource BtnChrome}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="Transparent" CornerRadius="8">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="#E5484D"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#A3ABBC"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" CornerRadius="9" Padding="12,10" Margin="0,2" Background="Transparent" BorderThickness="1" BorderBrush="Transparent">
              <StackPanel Orientation="Horizontal">
                <TextBlock x:Name="ic" Text="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}"
                           FontFamily="Segoe MDL2 Assets" FontSize="15" Width="30" VerticalAlignment="Center"/>
                <ContentPresenter VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="#1A1E29"/>
                <Setter Property="Foreground" Value="#F1F3F7"/>
              </Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#5B4BB0"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="Background" Value="#211D3D"/>
                <Setter TargetName="ic" Property="Foreground" Value="#A893FF"/>
                <Setter Property="Foreground" Value="#FFFFFF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Width="46" Height="26" Background="Transparent">
              <Border x:Name="track" CornerRadius="13" Background="#262B3A" BorderBrush="#363D4F" BorderThickness="1"/>
              <Ellipse x:Name="knob" Width="18" Height="18" Fill="#8B93A5" HorizontalAlignment="Left" Margin="4,0,0,0"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="track" Property="Background" Value="#7C5CFF"/>
                <Setter TargetName="track" Property="BorderBrush" Value="#7C5CFF"/>
                <Setter TargetName="knob" Property="Fill" Value="White"/>
                <Setter TargetName="knob" Property="HorizontalAlignment" Value="Right"/>
                <Setter TargetName="knob" Property="Margin" Value="0,0,4,0"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="track" Property="Opacity" Value="0.88"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="track" Property="BorderBrush" Value="#C9BCFF"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="8"/>
      <Setter Property="MinWidth" Value="8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb"><Border CornerRadius="4" Background="#2C3242"/></ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border CornerRadius="14" Background="{StaticResource Bg}" BorderBrush="{StaticResource Line}" BorderThickness="1">
    <Grid>
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="236"/>
        <ColumnDefinition Width="*"/>
      </Grid.ColumnDefinitions>

      <!-- ───── Kenar çubuğu ───── -->
      <Border Background="{StaticResource Panel}" CornerRadius="14,0,0,14" BorderBrush="{StaticResource Line}" BorderThickness="0,0,1,0">
        <Grid Margin="16,20,16,16">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>
          <StackPanel x:Name="Logo" Orientation="Horizontal" Margin="6,0,0,28" Background="Transparent">
            <Border Width="38" Height="38" CornerRadius="11">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                  <GradientStop Color="#8B6CFF" Offset="0"/>
                  <GradientStop Color="#6A4CE0" Offset="1"/>
                </LinearGradientBrush>
              </Border.Background>
              <Viewbox Width="22" Height="22">
                <Canvas Width="24" Height="24">
                  <Path Stroke="White" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"
                        Data="M4,8 L4,4 L8,4 M16,4 L20,4 L20,8 M4,16 L4,20 L8,20 M16,20 L20,20 L20,16"/>
                  <Path Stroke="White" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"
                        Data="M7,15 L11,11 L14,13 L18,8"/>
                </Canvas>
              </Viewbox>
            </Border>
            <StackPanel Margin="11,0,0,0" VerticalAlignment="Center">
              <TextBlock Text="ClearFrame" Foreground="{StaticResource Text}" FontSize="18" FontWeight="Bold"/>
              <TextBlock x:Name="VerText" Foreground="{StaticResource Muted}" FontSize="11"/>
            </StackPanel>
          </StackPanel>

          <StackPanel Grid.Row="1">
            <RadioButton x:Name="NavHome"    Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE80F;" Content="Genel bakış" IsChecked="True"/>
            <RadioButton x:Name="NavOpt"     Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE945;" Content="Optimizasyon"/>
            <RadioButton x:Name="NavGames"   Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE7FC;" Content="Oyunlar"/>
            <RadioButton x:Name="NavDrivers" Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE772;" Content="Sürücüler"/>
            <RadioButton x:Name="NavRestore" Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE7A7;" Content="Yedek ve geri al"/>
            <RadioButton x:Name="NavAbout"   Style="{StaticResource Nav}" GroupName="nav" Tag="&#xE946;" Content="Hakkında"/>
          </StackPanel>
        </Grid>
      </Border>

      <!-- ───── İçerik ───── -->
      <Grid Grid.Column="1">
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
          <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <Grid x:Name="Header" Background="Transparent" Margin="30,18,10,6">
          <StackPanel Margin="0,6,0,0">
            <TextBlock x:Name="PageTitle" FontSize="25" FontWeight="Bold" Foreground="{StaticResource Text}"/>
            <TextBlock x:Name="PageSub" FontSize="13" Foreground="{StaticResource Sub}" Margin="0,4,0,0"/>
          </StackPanel>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top">
            <Button x:Name="BtnMin"   Style="{StaticResource BtnChrome}" Content="&#xE921;"/>
            <Button x:Name="BtnClose" Style="{StaticResource BtnClose}"  Content="&#xE8BB;"/>
          </StackPanel>
        </Grid>

        <Grid Grid.Row="1" Margin="30,10,20,0">

          <!-- Genel bakış -->
          <ScrollViewer x:Name="PageHome" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,10,24">
              <Border Background="{StaticResource Card}" CornerRadius="14" Padding="26,22" BorderBrush="{StaticResource Line}" BorderThickness="1">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <Grid Width="128" Height="128">
                    <Ellipse Stroke="#232838" StrokeThickness="10"/>
                    <Path x:Name="ScoreArc" Stroke="{StaticResource Accent}" StrokeThickness="10"
                          StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                    <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center">
                      <TextBlock x:Name="ScoreText" Text="–" FontSize="38" FontWeight="Bold" Foreground="{StaticResource Text}" HorizontalAlignment="Center"/>
                      <TextBlock Text="/ 100" FontSize="12" Foreground="{StaticResource Muted}" HorizontalAlignment="Center" Margin="0,-4,0,0"/>
                    </StackPanel>
                  </Grid>
                  <StackPanel Grid.Column="1" Margin="26,0,20,0" VerticalAlignment="Center">
                    <TextBlock x:Name="ScoreTitle" FontSize="21" FontWeight="Bold" Foreground="{StaticResource Text}"/>
                    <TextBlock x:Name="ScoreDesc" FontSize="13" Foreground="{StaticResource Sub}" TextWrapping="Wrap" Margin="0,7,0,0" LineHeight="19"/>
                    <TextBlock x:Name="ScorePass" FontSize="12" Foreground="{StaticResource Muted}" Margin="0,8,0,0"/>
                  </StackPanel>
                  <StackPanel Grid.Column="2" VerticalAlignment="Center">
                    <Button x:Name="BtnRecommended" Style="{StaticResource BtnPrimary}" Content="Önerilenleri uygula" MinWidth="200"/>
                    <Button x:Name="BtnRescan" Style="{StaticResource BtnSecondary}" Content="Yeniden tara" Margin="0,8,0,0" MinWidth="200"/>
                  </StackPanel>
                </Grid>
              </Border>

              <TextBlock Text="Sistemin" Style="{StaticResource Section}"/>
              <UniformGrid x:Name="InfoGrid" Columns="3" Margin="0,0,-10,0"/>

              <TextBlock Text="Kontrol sonuçları" Style="{StaticResource Section}" Margin="0,18,0,12"/>
              <StackPanel x:Name="FindingsList"/>
            </StackPanel>
          </ScrollViewer>

          <!-- Optimizasyon -->
          <Grid x:Name="PageOpt" Visibility="Collapsed">
            <Grid.RowDefinitions>
              <RowDefinition Height="*"/>
              <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <StackPanel Margin="0,0,10,24">
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,0,0,10">
                  <Button x:Name="BtnAllOff" Style="{StaticResource BtnSecondary}" Content="Tümünü kapat" Margin="0,0,8,0"/>
                  <Button x:Name="BtnAllOn" Style="{StaticResource BtnSecondary}" Content="Tümünü aç"/>
                </StackPanel>
                <StackPanel x:Name="TweakList" Margin="0,4,0,0"/>
                <TextBlock Text="Araçlar" Style="{StaticResource Section}" Margin="0,18,0,12"/>
                <UniformGrid x:Name="ToolList" Columns="2" Margin="0,0,-10,0"/>
              </StackPanel>
            </ScrollViewer>
            <Border x:Name="PendingBar" Grid.Row="1" Visibility="Collapsed" Background="#1E1A38" BorderBrush="#3B3170"
                    BorderThickness="1" CornerRadius="12" Padding="20,12" Margin="0,8,10,14">
              <Grid>
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                  <TextBlock Text="&#xE946;" FontFamily="Segoe MDL2 Assets" Foreground="#A893FF" VerticalAlignment="Center"/>
                  <TextBlock x:Name="PendingText" Foreground="{StaticResource Text}" FontWeight="SemiBold" Margin="10,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                  <Button x:Name="BtnDiscard" Style="{StaticResource BtnSecondary}" Content="Vazgeç" Margin="0,0,8,0"/>
                  <Button x:Name="BtnApplyPending" Style="{StaticResource BtnPrimary}" Content="Değişiklikleri uygula"/>
                </StackPanel>
              </Grid>
            </Border>
          </Grid>

          <!-- Oyunlar -->
          <ScrollViewer x:Name="PageGames" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,10,24">
              <Border x:Name="GamesOff" Background="{StaticResource Card}" CornerRadius="14" Padding="24,22" BorderBrush="{StaticResource Line}" BorderThickness="1">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <StackPanel VerticalAlignment="Center" Margin="0,0,20,0">
                    <TextBlock Text="Oyunlar kapalı" FontSize="17" FontWeight="Bold" Foreground="{StaticResource Text}"/>
                    <TextBlock Text="Açarsan oyunlarını bulur ve her oyun için ipuçları gösterir." FontSize="13" Foreground="{StaticResource Sub}" TextWrapping="Wrap" Margin="0,6,0,0"/>
                  </StackPanel>
                  <Button x:Name="BtnGamesOn" Grid.Column="1" Style="{StaticResource BtnPrimary}" Content="Oyunları aç" MinWidth="160" VerticalAlignment="Center"/>
                </Grid>
              </Border>
              <StackPanel x:Name="GamesBar" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,0,0,10" Visibility="Collapsed">
                <Button x:Name="BtnGamesOff" Style="{StaticResource BtnSecondary}" Content="Oyunları kapat" Margin="0,0,8,0"/>
                <Button x:Name="BtnAddGame" Style="{StaticResource BtnPrimary}" Content="Oyun ekle"/>
              </StackPanel>
              <StackPanel x:Name="GamesList" Margin="0,4,0,0"/>
            </StackPanel>
          </ScrollViewer>

          <!-- Sürücüler -->
          <ScrollViewer x:Name="PageDrivers" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,10,24">
              <Border Background="{StaticResource Card}" CornerRadius="14" Padding="24,20" BorderBrush="{StaticResource Line}" BorderThickness="1">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <StackPanel VerticalAlignment="Center" Margin="0,0,20,0">
                    <TextBlock x:Name="DrvStatus" FontSize="17" FontWeight="Bold" Foreground="{StaticResource Text}" TextWrapping="Wrap"/>
                    <ProgressBar x:Name="DrvBar" IsIndeterminate="True" Height="3" Margin="0,12,0,0" Visibility="Collapsed"
                                 Foreground="{StaticResource Accent}" Background="#232838" BorderThickness="0"/>
                  </StackPanel>
                  <StackPanel Grid.Column="1" VerticalAlignment="Center">
                    <Button x:Name="BtnDrvAll" Style="{StaticResource BtnPrimary}" Content="Tümünü güncelle" MinWidth="190" Visibility="Collapsed"/>
                    <Button x:Name="BtnDrvScan" Style="{StaticResource BtnSecondary}" Content="Sürücüleri tara" Margin="0,8,0,0" MinWidth="190"/>
                  </StackPanel>
                </Grid>
              </Border>
              <StackPanel x:Name="DrvBoard" Margin="0,10,0,0"/>
              <StackPanel x:Name="DrvList" Margin="0,10,0,0"/>
            </StackPanel>
          </ScrollViewer>

          <!-- Yedek ve geri al -->
          <ScrollViewer x:Name="PageRestore" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,10,24">
              <Border Background="{StaticResource Card}" CornerRadius="14" Padding="24,22" BorderBrush="{StaticResource Line}" BorderThickness="1">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <StackPanel VerticalAlignment="Center" Margin="0,0,20,0">
                    <TextBlock Text="Her şey geri alınabilir" FontSize="19" FontWeight="Bold" Foreground="{StaticResource Text}"/>
                    <TextBlock FontSize="13" Foreground="{StaticResource Sub}" TextWrapping="Wrap" Margin="0,7,0,0" LineHeight="19"
                               Text="Değiştirilen her ayarın eski değeri saklanır."/>
                  </StackPanel>
                  <StackPanel Grid.Column="1" VerticalAlignment="Center">
                    <Button x:Name="BtnUndoAll" Style="{StaticResource BtnDanger}" Content="Tümünü geri al" MinWidth="210"/>
                    <Button x:Name="BtnRstrui" Style="{StaticResource BtnSecondary}" Content="Sistem Geri Yükleme'yi aç" Margin="0,8,0,0" MinWidth="210"/>
                    <Button x:Name="BtnFolder" Style="{StaticResource BtnSecondary}" Content="Yedek klasörünü aç" Margin="0,8,0,0" MinWidth="210"/>
                  </StackPanel>
                </Grid>
              </Border>
              <TextBlock Text="ClearFrame'in değiştirdikleri" Style="{StaticResource Section}"/>
              <StackPanel x:Name="BackupList"/>
            </StackPanel>
          </ScrollViewer>

          <!-- Hakkında -->
          <ScrollViewer x:Name="PageAbout" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,10,24">
              <Border Background="{StaticResource Card}" CornerRadius="14" Padding="24,22" BorderBrush="{StaticResource Line}" BorderThickness="1">
                <StackPanel>
                  <StackPanel Orientation="Horizontal">
                    <Border Width="40" Height="40" CornerRadius="12" VerticalAlignment="Center">
                      <Border.Background>
                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                          <GradientStop Color="#8B6CFF" Offset="0"/>
                          <GradientStop Color="#6A4CE0" Offset="1"/>
                        </LinearGradientBrush>
                      </Border.Background>
                      <Viewbox Width="24" Height="24">
                        <Canvas Width="24" Height="24">
                          <Path Stroke="White" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"
                                Data="M4,8 L4,4 L8,4 M16,4 L20,4 L20,8 M4,16 L4,20 L8,20 M16,20 L20,20 L20,16"/>
                          <Path Stroke="White" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"
                                Data="M7,15 L11,11 L14,13 L18,8"/>
                        </Canvas>
                      </Viewbox>
                    </Border>
                    <TextBlock Text="ClearFrame" FontSize="19" FontWeight="Bold" Foreground="{StaticResource Text}" VerticalAlignment="Center" Margin="13,0,0,0"/>
                  </StackPanel>
                  <TextBlock FontSize="13" Foreground="{StaticResource Sub}" TextWrapping="Wrap" Margin="0,8,0,0" LineHeight="20"
                             Text="Oyunların daha akıcı çalışması için. Yaptığı her şeyi geri alabilirsin."/>
                  <WrapPanel Margin="0,16,0,0">
                    <Button x:Name="BtnReport" Visibility="Collapsed" Style="{StaticResource BtnSecondary}" Content="Destek raporunu kopyala" Margin="0,0,8,8"/>
                    <Button x:Name="BtnSource" Visibility="Collapsed" Style="{StaticResource BtnSecondary}" Content="Kaynak kodu (GitHub)" Margin="0,0,8,8"/>
                    <Button x:Name="BtnUpdate" Style="{StaticResource BtnSecondary}" Content="Güncellemeleri denetle" Margin="0,0,8,8"/>
                  </WrapPanel>
                  <CheckBox x:Name="ChkUpdate" Foreground="{StaticResource Sub}" FontSize="12.5" Margin="0,4,0,0"
                            Content="Yeni sürüm çıkınca haber ver"/>
                  <TextBlock x:Name="LicenseText" FontSize="12" Foreground="{StaticResource Muted}" Margin="0,8,0,0" TextWrapping="Wrap"/>
                </StackPanel>
              </Border>

                                          <Border Visibility="Collapsed">
                <StackPanel x:Name="WeightList"/>
              </Border>

              <TextBox x:Name="LogBox" Visibility="Collapsed" Height="220" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
                       Background="#0A0C10" Foreground="#C9CED8" BorderBrush="{StaticResource Line}" BorderThickness="1"
                       FontFamily="Consolas" FontSize="12" Padding="10"/>
            </StackPanel>
          </ScrollViewer>
        </Grid>

        <Border Grid.Row="2" Visibility="Collapsed" BorderBrush="{StaticResource Line}" BorderThickness="0,1,0,0" Padding="30,9">
          <Grid>
            <TextBlock x:Name="StatusText" Foreground="{StaticResource Muted}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,0,200,0"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
              <Ellipse Width="7" Height="7" Fill="{StaticResource Good}" VerticalAlignment="Center"/>
              <TextBlock Text="Yönetici olarak çalışıyor" Foreground="{StaticResource Muted}" FontSize="12" Margin="7,0,0,0"/>
            </StackPanel>
          </Grid>
        </Border>
      </Grid>

      <!-- ───── Katmanlar: meşgul, onay, bildirim ───── -->
      <Grid x:Name="Busy" Grid.ColumnSpan="2" Background="#D90E1015" Visibility="Collapsed">
        <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
          <ProgressBar IsIndeterminate="True" Width="280" Height="4" Foreground="{StaticResource Accent}" Background="#232838" BorderThickness="0"/>
          <TextBlock x:Name="BusyText" Foreground="{StaticResource Text}" FontSize="14" Margin="0,16,0,0" HorizontalAlignment="Center"/>
        </StackPanel>
      </Grid>

      <Grid x:Name="Modal" Grid.ColumnSpan="2" Background="#B3000000" Visibility="Collapsed">
        <Border Width="520" Background="{StaticResource Panel}" CornerRadius="14" Padding="28,24" BorderBrush="{StaticResource Line}"
                BorderThickness="1" VerticalAlignment="Center" HorizontalAlignment="Center">
          <StackPanel>
            <TextBlock x:Name="ModalTitle" FontSize="18" FontWeight="Bold" Foreground="{StaticResource Text}" TextWrapping="Wrap"/>
            <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto" Margin="0,10,0,0">
              <TextBlock x:Name="ModalText" FontSize="13" Foreground="{StaticResource Sub}" TextWrapping="Wrap" LineHeight="20"/>
            </ScrollViewer>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,24,0,0">
              <Button x:Name="ModalCancel" Style="{StaticResource BtnSecondary}" Content="Vazgeç" Margin="0,0,8,0"/>
              <Button x:Name="ModalOk" Style="{StaticResource BtnPrimary}" Content="Devam et"/>
            </StackPanel>
          </StackPanel>
        </Border>
      </Grid>

      <Border x:Name="Toast" Grid.ColumnSpan="2" Visibility="Collapsed" HorizontalAlignment="Right" VerticalAlignment="Bottom"
              Margin="0,0,26,52" Background="{StaticResource Card}" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="10" Padding="16,12">
        <StackPanel Orientation="Horizontal">
          <TextBlock x:Name="ToastIco" FontFamily="Segoe MDL2 Assets" FontSize="14" VerticalAlignment="Center"/>
          <TextBlock x:Name="ToastText" Foreground="{StaticResource Text}" Margin="10,0,0,0" TextWrapping="Wrap" MaxWidth="380" VerticalAlignment="Center"/>
        </StackPanel>
      </Border>
    </Grid>
  </Border>
</Window>
'@
[xml]$xaml = $xamlText.Replace('__NS__', $NS)

$script:Win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
function El([string]$Name) { return $script:Win.FindName($Name) }
$BC = New-Object Windows.Media.BrushConverter
function Br([string]$Hex) { return $BC.ConvertFromString($Hex) }
function New-Fragment([string]$X) { return [Windows.Markup.XamlReader]::Parse($X.Replace('__NS__', $NS)) }

$script:LogBox   = El 'LogBox'
$script:StatusEl = El 'StatusText'
(El 'VerText').Text     = "Sürüm $AppVersion"
(El 'LicenseText').Text = "Sürüm $AppVersion"

# Küçük ekranlara sığdır (1366×768, yüksek DPI)
$wa = [Windows.SystemParameters]::WorkArea
if ($script:Win.Height -gt $wa.Height - 16) { $script:Win.Height = [math]::Max(560, $wa.Height - 16) }
if ($script:Win.Width  -gt $wa.Width  - 16) { $script:Win.Width  = [math]::Max(900, $wa.Width - 16) }

# Görev çubuğunda PowerShell simgesi yerine uygulama simgesi
try {
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $bg = New-Object Windows.Media.LinearGradientBrush
    $bg.StartPoint = New-Object Windows.Point(0, 0); $bg.EndPoint = New-Object Windows.Point(1, 1)
    $bg.GradientStops.Add((New-Object Windows.Media.GradientStop([Windows.Media.ColorConverter]::ConvertFromString('#8B6CFF'), 0)))
    $bg.GradientStops.Add((New-Object Windows.Media.GradientStop([Windows.Media.ColorConverter]::ConvertFromString('#6A4CE0'), 1)))
    $dc.DrawRoundedRectangle($bg, $null, (New-Object Windows.Rect(0, 0, 64, 64)), 15, 15)
    $pen = New-Object Windows.Media.Pen([Windows.Media.Brushes]::White, 4.6)
    $pen.StartLineCap = 'Round'; $pen.EndLineCap = 'Round'; $pen.LineJoin = 'Round'
    # Logo: dört köşe çerçevesi + yükselen performans çizgisi (24'lük ızgaradan 64'e ölçekli)
    $geo = [Windows.Media.Geometry]::Parse('M14,24 L14,14 L24,14 M40,14 L50,14 L50,24 M14,40 L14,50 L24,50 M40,50 L50,50 L50,40 M20,40 L30,29 L37,34 L48,20')
    $dc.DrawGeometry($null, $pen, $geo)
    $dc.Close()
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap(64, 64, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv)
    $script:Win.Icon = [Windows.Media.Imaging.BitmapFrame]::Create($bmp)
} catch { }

# ───── Ortak yardımcılar ─────
function Pump { $script:Win.Dispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::Background) }

function Set-Busy([bool]$On, [string]$Text = '') {
    (El 'BusyText').Text = $Text
    (El 'Busy').Visibility = if ($On) { 'Visible' } else { 'Collapsed' }
    Pump
}

# Bağlantıları yönetici yetkisiyle değil, normal kullanıcı olarak aç (tarayıcı yönetici olarak çalışmasın)
function Open-Link([string]$Target) { Start-Process explorer.exe -ArgumentList "`"$Target`"" }

# Yenileme hızının seçildiği "Gelişmiş görüntü ayarları" sayfasını açar.
# Win11'de doğrudan adresi var. Win10'da yok: Ekran sayfası açılır ve oradaki bağlantı
# UI Automation ile (dilden bağımsız AutomationId) arka planda tıklanır.
function Open-RefreshRatePage {
    if ($IsWin11) { Open-Link 'ms-settings:display-advanced'; return }
    Open-Link 'ms-settings:display'
    Invoke-Async -Work {
        Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
        $ae   = [Windows.Automation.AutomationElement]
        $id   = 'SystemSettings_Display_AdvancedDisplaySettings_HyperlinkButton'
        $cWin = New-Object Windows.Automation.PropertyCondition($ae::ClassNameProperty, 'ApplicationFrameWindow')
        $cId  = New-Object Windows.Automation.PropertyCondition($ae::AutomationIdProperty, $id)
        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Milliseconds 250
            foreach ($w in $ae::RootElement.FindAll('Children', $cWin)) {
                $link = $w.FindFirst('Descendants', $cId)
                if ($link) {
                    $p = $link.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)
                    $p.Invoke(); return
                }
            }
        }
    } -Done { }
}

# İşi ayrı bir runspace'te (arka planda) çalıştırır, bitince $Done'ı UI iş parçacığında çağırır.
# Pencere donmadan ağır tarama/ağ işleri yapılabilsin diye. Fonksiyonlar ${function:} ile aynen aktarılır.
function Invoke-Async {
    param([scriptblock]$Work, [scriptblock]$Done, [hashtable]$Vars, [string[]]$Funcs)
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'MTA'
    $rs.ThreadOptions  = 'ReuseThread'
    $rs.Open()
    if ($Vars) { foreach ($k in $Vars.Keys) { $rs.SessionStateProxy.SetVariable($k, $Vars[$k]) } }
    $pre = ''
    if ($Funcs) { foreach ($n in $Funcs) { $pre += "function $n {`n$((Get-Item ""function:$n"").ScriptBlock)`n}`n" } }
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($pre + "`n" + $Work.ToString())
    $h = $ps.BeginInvoke()
    $t = New-Object Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds(120)
    $t.Add_Tick({
        if (-not $h.IsCompleted) { return }
        $t.Stop()
        $res = $null
        try { $res = @($ps.EndInvoke($h)) } catch { }
        try { $ps.Dispose(); $rs.Close() } catch { }
        try { & $Done $res } catch { Log "Async hata: $($_.Exception.Message)" }
    }.GetNewClosure())
    $t.Start()
}

# Sistem taramasını arka planda yapar; pencere anında açılır, sonuç gelince doldurulur.
# Herhangi bir sorun olursa senkron taramaya düşer (hiçbir koşulda boş ekran kalmaz).
function Start-ScanJob([scriptblock]$Then) {
    $script:ScanThen = $Then
    $funcs = 'Get-RegValue', 'Get-ActiveScheme', 'Get-ActiveSchemeName', 'Test-PerfPlan',
             'Get-SteamLibraries', 'Find-SteamGame', 'Find-UninstallGame', 'Find-EpicGame',
             'Get-MediaType', 'New-CustomGame', 'Get-Games', 'Get-SystemInfo'
    $vars = @{ State = $State; HighPerf = $HighPerf; UltimateTemplate = $UltimateTemplate
               GameDefs = $GameDefs; IsWin11 = $IsWin11; GuidRx = $GuidRx }
    try {
        Invoke-Async -Funcs $funcs -Vars $vars -Work { $script:MediaCache = @{}; Get-SystemInfo } -Done {
            param($res)
            $sys = if ($res) { @($res)[-1] } else { $null }
            if (-not $sys -or -not $sys.Cpu) { $sys = Get-SystemInfo }   # güvenlik ağı
            $script:Sys = $sys
            & $script:ScanThen
        }
    } catch {
        $script:Sys = Get-SystemInfo
        & $script:ScanThen
    }
}

# Taramanın sonucunu ekrana basar (başlangıçta ya da "Yeniden tara" sonrası)
function Show-ScanResult {
    Render-Home; Render-Games; Refresh-Tweaks
    Set-Busy $false
    Log ('Sistem tarandı ({0:HH:mm}).' -f (Get-Date))
    if ($script:StateWarning) { Show-Toast $script:StateWarning 'warn' }
    elseif ($script:Sys.OtherUser) { Show-Toast 'Dikkat: farklı bir yönetici hesabıyla çalışıyor. Ayrıntı Genel bakış sayfasında.' 'warn' }
}

function Start-AsyncScan {
    Set-Busy $true 'Sistem taranıyor...'
    Start-ScanJob { Show-ScanResult }
}

# Başlangıçta ya da düğmeyle GitHub'dan en son sürümü sorar (hiçbir veri gönderilmez).
# Yeni sürüm varsa ve kullanıcı onaylarsa: MSI indirilir, sürüm notundaki SHA256 ile doğrulanır,
# sessizce kurulur (eski sürüm MSI tarafından otomatik kaldırılır) ve ClearFrame yeniden açılır.
function Start-UpdateCheck([switch]$Manual) {
    $script:UpdManual = [bool]$Manual
    Invoke-Async -Vars @{ RepoUrl = $RepoUrl } -Work {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $api = ($RepoUrl -replace 'github\.com', 'api.github.com/repos') + '/releases/latest'
            $r = Invoke-RestMethod -Uri $api -Headers @{ 'User-Agent' = 'ClearFrame' } -TimeoutSec 6
            $a = @($r.assets | Where-Object { $_.name -like '*.msi' })[0]
            $h = ''
            if ($a -and "$($r.body)" -match ([regex]::Escape($a.name) + '\s+([A-Fa-f0-9]{64})')) { $h = $Matches[1] }
            @{ Tag = "$($r.tag_name)"; Url = "$($a.browser_download_url)"; Name = "$($a.name)"; Hash = $h }
        } catch { $null }
    } -Done {
        param($res)
        $u = if ($res) { @($res)[0] } else { $null }
        $latest = if ($u) { $u.Tag -replace '^[vV]', '' } else { '' }
        if (-not $latest) {
            if ($script:UpdManual) { Show-Toast 'Sürüm bilgisine ulaşılamadı. İnternet bağlantını kontrol et.' 'warn' }
            return
        }
        $isNewer = $false
        try { $isNewer = ([version]$latest -gt [version]$AppVersion) } catch { $isNewer = ($latest -ne $AppVersion) }
        if (-not $isNewer) {
            if ($script:UpdManual) { Show-Toast "En güncel sürümü kullanıyorsun ($AppVersion)." 'good' }
            return
        }
        if (Show-Confirm 'Yeni sürüm var' "ClearFrame $($u.Tag) çıktı (şu an $AppVersion).`n`nŞimdi güncellensin mi? ClearFrame kapanıp yeni sürümle yeniden açılır." 'Güncelle') {
            Start-UpdateInstall $u
        }
    }
}

function Start-UpdateInstall($u) {
    $okUrl = $u.Url -like "$RepoUrl/releases/download/*"
    if (-not $okUrl -or $u.Hash.Length -ne 64) {
        Show-Toast 'Güncelleme dosyası doğrulanamadı; indirme sayfası açılıyor.' 'warn'
        Open-Link "$RepoUrl/releases/latest"; return
    }
    $script:UpdInfo = $u
    Set-Busy $true 'Güncelleme indiriliyor...'
    $dir = Join-Path $env:TEMP 'ClearFrame-guncelleme'
    Invoke-Async -Vars @{ U = $u; Dir = $dir } -Work {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            if (-not (Test-Path $Dir)) { New-Item -ItemType Directory -Path $Dir -Force | Out-Null }
            $f = Join-Path $Dir ([IO.Path]::GetFileName($U.Name))
            (New-Object Net.WebClient).DownloadFile($U.Url, $f)
            if ((Get-FileHash $f -Algorithm SHA256).Hash -ne $U.Hash.ToUpper()) { Remove-Item $f -Force; 'HASH' }
            else { $f }
        } catch { 'ERR' }
    } -Done {
        param($res)
        $f = "$(@($res)[0])"
        Set-Busy $false
        if ($f -eq 'HASH') { Show-Toast 'İndirilen dosyanın özeti tutmadı; güncelleme iptal edildi.' 'bad'; return }
        if (-not $f -or $f -eq 'ERR' -or -not (Test-Path $f)) { Show-Toast 'Güncelleme indirilemedi. İnternet bağlantını kontrol et.' 'bad'; return }
        # Kurulu klasörde çalışıyorsak aynı klasöre kur; yoksa varsayılan klasöre
        $here = Join-Path $PSScriptRoot 'ClearFrame.exe'
        if (Test-Path $here) { $exe = $here; $dirArg = " INSTALLFOLDER=`"$PSScriptRoot`"" }
        else { $exe = Join-Path $env:LOCALAPPDATA 'Programs\ClearFrame\ClearFrame.exe'; $dirArg = '' }
        $q = { param($x) $x -replace "'", "''" }   # tek tırnaklı dizgiler için kaçış
        # Bu pencere kapanınca MSI'ı sessizce kurup ClearFrame'i yeniden açan görünmez yardımcı
        $cmd = "Wait-Process -Id $PID -ErrorAction SilentlyContinue; " +
               "`$p = Start-Process msiexec.exe -ArgumentList '/i `"$(& $q $f)`" /passive /norestart$(& $q $dirArg)' -Wait -PassThru; " +
               "if (`$p.ExitCode -eq 0 -or `$p.ExitCode -eq 3010) { Start-Process '$(& $q $exe)' }; " +
               "Remove-Item '$(& $q $f)' -Force -ErrorAction SilentlyContinue"
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        [void][Diagnostics.Process]::Start($psi)
        Log "Güncelleme kuruluyor: $($script:UpdInfo.Tag)"
        $script:Win.Close()
    }
}

# Her düğme bu korumadan geçer: aynı anda iki işlem başlamaz, hata olursa ekran takılı kalmaz
$script:Working = $false
function Invoke-Safe([scriptblock]$Action) {
    if ($script:Working) { return }
    $script:Working = $true
    try { & $Action }
    catch {
        Log "HATA: $($_.Exception.Message)"
        Show-Toast "Bir hata oluştu: $($_.Exception.Message)" 'bad'
    }
    finally { $script:Working = $false; Set-Busy $false }
}

$script:ModalResult = $false
$script:ModalFrame  = $null
function Show-Confirm([string]$Title, [string]$Text, [string]$OkText = 'Devam et', [switch]$Danger, [string]$CancelText = 'Vazgeç') {
    (El 'ModalCancel').Content = $CancelText
    (El 'ModalTitle').Text = $Title
    (El 'ModalText').Text  = $Text
    $ok = El 'ModalOk'
    $ok.Content = $OkText
    $ok.Style = $script:Win.FindResource($(if ($Danger) { 'BtnDanger' } else { 'BtnPrimary' }))
    $script:ModalResult = $false
    (El 'Modal').Visibility = 'Visible'
    $ok.Focus() | Out-Null
    $script:ModalFrame = New-Object Windows.Threading.DispatcherFrame
    [Windows.Threading.Dispatcher]::PushFrame($script:ModalFrame)     # kullanıcı seçene kadar bekler
    (El 'Modal').Visibility = 'Collapsed'
    return $script:ModalResult
}
function Close-Modal([bool]$Result) { $script:ModalResult = $Result; if ($script:ModalFrame) { $script:ModalFrame.Continue = $false } }
(El 'ModalOk').Add_Click({ Close-Modal $true })
(El 'ModalCancel').Add_Click({ Close-Modal $false })

$script:ToastTimer = New-Object Windows.Threading.DispatcherTimer
$script:ToastTimer.Interval = [TimeSpan]::FromSeconds(5)
$script:ToastTimer.Add_Tick({ (El 'Toast').Visibility = 'Collapsed'; $script:ToastTimer.Stop() })
function Show-Toast([string]$Text, [string]$Kind = 'good') {
    $ico = El 'ToastIco'
    switch ($Kind) {
        'warn'  { $ico.Text = [char]0xE7BA; $ico.Foreground = Br '#FFB547' }
        'bad'   { $ico.Text = [char]0xE711; $ico.Foreground = Br '#FF5C6C' }
        default { $ico.Text = [char]0xE73E; $ico.Foreground = Br '#3DD68C' }
    }
    (El 'ToastText').Text = $Text
    (El 'Toast').Visibility = 'Visible'
    $script:ToastTimer.Stop(); $script:ToastTimer.Start()
}

# ════════════════════════ Genel bakış ════════════════════════
function Set-Score([int]$Score) {
    $angle = [math]::Max(0.5, [math]::Min(359.9, $Score * 3.6))
    $rad = ($angle - 90) * [math]::PI / 180
    $x = 64 + 59 * [math]::Cos($rad); $y = 64 + 59 * [math]::Sin($rad)
    $large = if ($angle -gt 180) { 1 } else { 0 }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $data = [string]::Format($inv, 'M 64,5 A 59,59 0 {0} 1 {1:0.##},{2:0.##}', $large, $x, $y)
    $arc = El 'ScoreArc'
    $arc.Data = [Windows.Media.Geometry]::Parse($data)
    if ($Score -ge 80) {
        $arc.Stroke = Br '#3DD68C'; (El 'ScoreTitle').Text = 'Sistemin iyi durumda'
    } elseif ($Score -ge 55) {
        $arc.Stroke = Br '#FFB547'; (El 'ScoreTitle').Text = 'İyileştirilebilir'
    } else {
        $arc.Stroke = Br '#FF5C6C'; (El 'ScoreTitle').Text = 'Dikkat gerekiyor'
    }
    (El 'ScoreText').Text = "$Score"
    $anim = New-Object Windows.Media.Animation.DoubleAnimation([double]0, [double]1, (New-Object Windows.Duration([TimeSpan]::FromMilliseconds(500))))
    $arc.BeginAnimation([Windows.UIElement]::OpacityProperty, $anim)
}

function Add-InfoCard([string]$Label, [string]$Value, [string]$Sub) {
    $c = New-Fragment @'
<Border __NS__ CornerRadius="12" Padding="16,14" Margin="0,0,10,10" Background="{DynamicResource Card}" BorderThickness="1" BorderBrush="{DynamicResource Line}">
  <StackPanel>
    <TextBlock x:Name="L" Foreground="{DynamicResource Muted}" FontSize="11" FontWeight="SemiBold"/>
    <TextBlock x:Name="V" Foreground="{DynamicResource Text}" FontSize="15" FontWeight="SemiBold" Margin="0,7,0,0" TextTrimming="CharacterEllipsis"/>
    <TextBlock x:Name="S" Foreground="{DynamicResource Sub}" FontSize="12" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
  </StackPanel>
</Border>
'@
    $c.FindName('L').Text = $Label
    $v = $c.FindName('V'); $v.Text = $Value; $v.ToolTip = $Value
    $s = $c.FindName('S'); $s.Text = $Sub; $s.ToolTip = $Sub
    [void](El 'InfoGrid').Children.Add($c)
}

function Add-FindingRow($F) {
    $c = New-Fragment @'
<Border __NS__ CornerRadius="12" Padding="16,13" Margin="0,0,0,8" Background="{DynamicResource Card}" BorderThickness="1" BorderBrush="{DynamicResource Line}">
  <Grid>
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="Auto"/>
      <ColumnDefinition Width="*"/>
      <ColumnDefinition Width="Auto"/>
    </Grid.ColumnDefinitions>
    <Border x:Name="Dot" Width="32" Height="32" CornerRadius="16" VerticalAlignment="Top">
      <TextBlock x:Name="Ico" FontFamily="Segoe MDL2 Assets" FontSize="13" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel Grid.Column="1" Margin="14,0,14,0" VerticalAlignment="Center">
      <TextBlock x:Name="T" FontWeight="SemiBold" FontSize="14" Foreground="{DynamicResource Text}" TextWrapping="Wrap"/>
      <TextBlock x:Name="D" Foreground="{DynamicResource Sub}" FontSize="12.5" TextWrapping="Wrap" Margin="0,3,0,0" LineHeight="18"/>
    </StackPanel>
    <Button x:Name="Act" Grid.Column="2" Style="{DynamicResource BtnSecondary}" VerticalAlignment="Center" Visibility="Collapsed" Padding="16,7"/>
  </Grid>
</Border>
'@
    $dot = $c.FindName('Dot'); $ico = $c.FindName('Ico')
    switch ($F.Sev) {
        'bad'   { $dot.Background = Br '#3A1A22'; $ico.Foreground = Br '#FF5C6C'; $ico.Text = [char]0xE711 }
        'warn'  { $dot.Background = Br '#3A2E14'; $ico.Foreground = Br '#FFB547'; $ico.Text = [char]0xE7BA }
        'info'  { $dot.Background = Br '#16284A'; $ico.Foreground = Br '#7DB2FF'; $ico.Text = [char]0xE946 }
        default { $dot.Background = Br '#163326'; $ico.Foreground = Br '#3DD68C'; $ico.Text = [char]0xE73E }
    }
    $c.FindName('T').Text = $F.Title
    $c.FindName('D').Text = $F.Text
    if ($F.Fix) {
        $b = $c.FindName('Act')
        $b.Content = $F.FixText; $b.Tag = $F.Fix; $b.Visibility = 'Visible'
        $b.Add_Click({ $tag = $this.Tag; Invoke-Safe { Invoke-Fix $tag } })
    }
    [void](El 'FindingsList').Children.Add($c)
}

function Render-Home {
    $s = $script:Sys
    $grid = El 'InfoGrid'; $grid.Children.Clear()
    $drv = if ($s.GpuDate) { "Sürücü $($s.GpuDriver) · {0:dd.MM.yyyy}" -f $s.GpuDate } else { "Sürücü $($s.GpuDriver)" }
    $ch  = if ($s.RamCount -ge 2) { 'çok kanal' } elseif ($s.RamCount -eq 1) { 'tek kanal' } else { '' }
    Add-InfoCard 'İŞLEMCİ'     $s.Cpu $s.CpuSub
    Add-InfoCard 'EKRAN KARTI' $(if ($s.Gpu) { $s.Gpu } else { 'Okunamadı' }) $(if ($s.GpuAll -and $s.GpuAll -ne $s.Gpu) { $s.GpuAll } else { $drv })
    Add-InfoCard 'BELLEK'      "$($s.RamGB) GB · $($s.RamSpeed) MT/s" ("$($s.RamCount) modül · $ch" + $(if ($s.RamDdr5) { ' · DDR5' }))
    Add-InfoCard 'EKRAN'       $(if ($s.Hz) { "$($s.Hz) Hz" } else { 'Okunamadı' }) ("$($s.Res)" + $(if ($s.HzMax) { " · en fazla $($s.HzMax) Hz" }))
    Add-InfoCard 'GÜÇ PLANI'   $s.PlanName $(if ($s.PlanPerf) { 'Performans odaklı' } else { 'Dengeli / tasarruf' })
    Add-InfoCard 'DİSK (C:)'   "$($s.DiskFree) GB boş" "Toplam $($s.DiskTotal) GB"

    $list = El 'FindingsList'; $list.Children.Clear()
    $fs = @(Get-Findings $s)
    $pen = 0; foreach ($x in $fs) { $pen += [int]$x.Pen }
    Set-Score ([math]::Max(0, 100 - $pen))
    $issues  = @($fs | Where-Object { $_.Sev -in @('bad', 'warn') })
    $goods   = @($fs | Where-Object { $_.Sev -eq 'good' })
    $infos   = @($fs | Where-Object { $_.Sev -eq 'info' })
    $fixable = @($issues | Where-Object { $_.Fix -in @('guc', 'dvr', 'oyunmodu') })
    (El 'ScoreDesc').Text = if (-not $issues.Count) {
        'Büyük bir sorun bulunmadı. İstersen Optimizasyon ve Oyunlar sayfalarına göz at.'
    } else {
        "$($issues.Count) konu bulundu" + $(if ($fixable.Count) { ", $($fixable.Count) tanesi tek tıkla düzeltilebilir." } else { '. Aşağıda ne yapman gerektiği yazıyor.' })
    }
    (El 'ScorePass').Text = "$($issues.Count + $goods.Count) kontrolden $($goods.Count) tanesi geçti · skor bir rehberdir, FPS ölçümü değildir"
    foreach ($f in ($issues + $infos + $goods)) { Add-FindingRow $f }
}

function Invoke-Rescan([switch]$Quiet, [switch]$KeepPending) {
    if (-not $Quiet) { Set-Busy $true 'Sistem taranıyor...' }
    $script:Sys = Get-SystemInfo
    Render-Home
    Render-Games
    Refresh-Tweaks -KeepPending:$KeepPending
    Log ('Sistem tarandı ({0:HH:mm}).' -f (Get-Date))
}

function Open-DriverPage {
    $g = "$($script:Sys.Gpu)"
    $url = if ($g -match 'NVIDIA|GeForce') { 'https://www.nvidia.com/tr-tr/drivers/' }
           elseif ($g -match 'AMD|Radeon')  { 'https://www.amd.com/en/support/download/drivers.html' }
           else { 'https://www.intel.com/content/www/us/en/support/intel-driver-support-assistant.html' }
    Open-Link $url
}

function Invoke-Fix([string]$Fix) {
    switch ($Fix) {
        'driver'  { Open-DriverPage; return }
        'display' { Open-RefreshRatePage; return }
        'startup' { Open-Link 'ms-settings:startupapps'; return }
        'coreiso' { Open-Link 'windowsdefender://coreisolation'; return }
        'games'   { (El 'NavGames').IsChecked = $true; return }
        'temp'    { Invoke-CleanTemp; return }
    }
    $t = $Tweaks | Where-Object { $_.Id -eq $Fix } | Select-Object -First 1
    if ($t) { Invoke-Changes @($t) @() }
}

# ════════════════════════ Optimizasyon ════════════════════════
$script:Cards = @{}
$script:Cur = @{}

foreach ($t in $Tweaks) {
    $c = New-Fragment @'
<Border __NS__ CornerRadius="12" Padding="20,16" Margin="0,0,0,10" Background="{DynamicResource Card}" BorderThickness="1" BorderBrush="{DynamicResource Line}">
  <Grid>
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="*"/>
      <ColumnDefinition Width="Auto"/>
    </Grid.ColumnDefinitions>
    <StackPanel>
      <WrapPanel>
        <TextBlock x:Name="T" FontSize="15" FontWeight="SemiBold" Foreground="{DynamicResource Text}" VerticalAlignment="Center" Margin="0,0,10,0"/>
        <Border x:Name="BadgeB" CornerRadius="10" Padding="9,2" Margin="0,0,6,0" VerticalAlignment="Center">
          <TextBlock x:Name="Badge" FontSize="11" FontWeight="SemiBold"/>
        </Border>
        <Border x:Name="RecB" CornerRadius="10" Padding="9,2" Margin="0,0,6,0" Background="#211D3D" VerticalAlignment="Center" Visibility="Collapsed">
          <TextBlock Text="Önerilen" FontSize="11" FontWeight="SemiBold" Foreground="#A893FF"/>
        </Border>
        <Border x:Name="RstB" CornerRadius="10" Padding="9,2" Background="#232838" VerticalAlignment="Center" Visibility="Collapsed">
          <TextBlock x:Name="Rst" FontSize="11" Foreground="#A3ABBC"/>
        </Border>
      </WrapPanel>
      <TextBlock x:Name="D" TextWrapping="Wrap" Foreground="{DynamicResource Sub}" Margin="0,7,0,0" FontSize="13" LineHeight="19"/>
      <StackPanel Orientation="Horizontal" Margin="0,9,0,0">
        <TextBlock x:Name="St" FontSize="12" VerticalAlignment="Center"/>
        <Button x:Name="TechBtn" Visibility="Collapsed" Style="{DynamicResource BtnLink}" Content="Teknik ayrıntı" VerticalAlignment="Center"/>
      </StackPanel>
      <Border x:Name="TechBox" Visibility="Collapsed" Background="#0F1218" CornerRadius="8" Padding="12,10" Margin="0,10,0,0" BorderBrush="{DynamicResource Line}" BorderThickness="1">
        <TextBlock x:Name="Tech" FontFamily="Consolas" FontSize="11.5" Foreground="#C9CED8" TextWrapping="Wrap" LineHeight="17"/>
      </Border>
    </StackPanel>
    <CheckBox x:Name="Sw" Grid.Column="1" Style="{DynamicResource Switch}" VerticalAlignment="Center" Margin="24,0,0,0"/>
  </Grid>
</Border>
'@
    $c.FindName('T').Text = $t.Ad
    $c.FindName('D').Text = $t.Aciklama
    $c.FindName('Badge').Text = $t.Etki
    $c.FindName('Tech').Text = Get-TechText $t
    $bb = $c.FindName('BadgeB'); $bt = $c.FindName('Badge')
    switch ($t.Renk) {
        'blue'  { $bb.Background = Br '#16284A'; $bt.Foreground = Br '#7DB2FF' }
        'amber' { $bb.Background = Br '#3A2E14'; $bt.Foreground = Br '#FFB547' }
        default { $bb.Background = Br '#232838'; $bt.Foreground = Br '#A3ABBC' }
    }
    if ($t.Oneri) { $c.FindName('RecB').Visibility = 'Visible' }
    if ($t.Restart -or $t.Relogin) {
        $c.FindName('RstB').Visibility = 'Visible'
        $c.FindName('Rst').Text = if ($t.Restart) { 'Yeniden başlatma gerekir' } else { 'Oturum yeniden açılmalı' }
    }
    $tb = $c.FindName('TechBtn'); $tb.Tag = $c.FindName('TechBox')
    $tb.Add_Click({
        $box = $this.Tag
        if ($box.Visibility -eq 'Visible') { $box.Visibility = 'Collapsed'; $this.Content = 'Teknik ayrıntı' }
        else { $box.Visibility = 'Visible'; $this.Content = 'Teknik ayrıntıyı gizle' }
    })
    $sw = $c.FindName('Sw')
    $sw.Add_Click({ Update-Pending })
    [void](El 'TweakList').Children.Add($c)
    $script:Cards[$t.Id] = @{ Sw = $sw; St = $c.FindName('St') }
}

function Refresh-Tweaks([switch]$KeepPending) {
    foreach ($t in $Tweaks) {
        $card = $script:Cards[$t.Id]
        $wasPending = $KeepPending -and $script:Cur.ContainsKey($t.Id) -and ([bool]$card.Sw.IsChecked -ne $script:Cur[$t.Id])
        $on = Test-Tweak $t
        $script:Cur[$t.Id] = $on
        if (-not $wasPending) { $card.Sw.IsChecked = $on }
        if ($on) { $card.St.Text = '●  Şu an etkin'; $card.St.Foreground = Br '#3DD68C' }
        else     { $card.St.Text = '○  Şu an kapalı'; $card.St.Foreground = Br '#7D8597' }
    }
    Update-Pending
}

function Get-Pending {
    $on = @(); $off = @()
    foreach ($t in $Tweaks) {
        $want = [bool]$script:Cards[$t.Id].Sw.IsChecked
        if ($want -and -not $script:Cur[$t.Id]) { $on += $t }
        elseif (-not $want -and $script:Cur[$t.Id]) { $off += $t }
    }
    return @{ On = $on; Off = $off }
}

function Update-Pending {
    $p = Get-Pending
    $n = $p.On.Count + $p.Off.Count
    $bar = El 'PendingBar'
    if ($n) { (El 'PendingText').Text = "$n değişiklik bekliyor"; $bar.Visibility = 'Visible' }
    else { $bar.Visibility = 'Collapsed' }
}

function Invoke-Changes($On, $Off) {
    $On = @($On); $Off = @($Off)

    # ClearFrame'in yapmadığı (zaten etkin olan) bir ayar kapatılmak istenirse: elimizde eski değer yok
    $noBackup = @($Off | Where-Object { -not (Test-HasBackup $_) })
    if ($noBackup.Count) {
        $Off = @($Off | Where-Object { Test-HasBackup $_ })
        foreach ($t in $noBackup) { $script:Cards[$t.Id].Sw.IsChecked = $true }
        Show-Toast ("Şu ayar(lar) zaten sistemde etkindi; ClearFrame değiştirmediği için geri alınacak yedek yok: " + (($noBackup | ForEach-Object { $_.Ad }) -join ', ')) 'warn'
        Update-Pending
    }
    if (-not ($On.Count + $Off.Count)) { return }

    $lines = @()
    if ($On.Count)  { $lines += 'Açılacak: '      + (($On  | ForEach-Object { $_.Ad }) -join ', ') }
    if ($Off.Count) { $lines += 'Geri alınacak: ' + (($Off | ForEach-Object { $_.Ad }) -join ', ') }
    if ($On.Count)  { $lines += ''; $lines += 'Önce eski değerler ClearFrame yedeğine yazılır ve Windows geri yükleme noktası açılmaya çalışılır.' }
    if (-not (Show-Confirm 'Değişiklikler uygulansın mı?' ($lines -join "`n") 'Uygula')) { return }

    if ($On.Count) { New-RestorePoint }
    $restart = $false; $relogin = $false; $err = 0
    foreach ($t in $On) {
        Set-Busy $true "$($t.Ad) uygulanıyor..."
        try {
            Invoke-TweakApply $t
            Log "Uygulandı: $($t.Ad)"
            if ($t.Restart) { $restart = $true }; if ($t.Relogin) { $relogin = $true }
        } catch { $err++; Log "HATA ($($t.Ad)): $($_.Exception.Message)" }
    }
    foreach ($t in $Off) {
        Set-Busy $true "$($t.Ad) geri alınıyor..."
        try {
            if (Invoke-TweakUndo $t) { Log "Geri alındı: $($t.Ad)" }
            if ($t.Restart) { $restart = $true }; if ($t.Relogin) { $relogin = $true }
        } catch { $err++; Log "HATA ($($t.Ad)): $($_.Exception.Message)" }
    }

    Set-Busy $true 'Sistem yeniden taranıyor...'
    Invoke-Rescan -Quiet
    Refresh-Backup

    if ($err) { Show-Toast "$err işlemde hata oluştu. Ayrıntılar: Hakkında > İşlem günlüğü." 'bad' }
    elseif ($restart) { Show-Toast 'Tamamlandı. Bazı ayarlar bilgisayarı yeniden başlatınca etkinleşir.' 'good' }
    elseif ($relogin) { Show-Toast 'Tamamlandı. Fare ayarı oturumu kapatıp açınca etkinleşir.' 'good' }
    else { Show-Toast 'Tamamlandı. Değişiklikler uygulandı.' 'good' }
}

# Geçici dosya temizliği: sadece 1 günden eski DOSYALAR silinir, kısayol/bağlantı klasörlerine (junction) girilmez,
# klasörler yalnızca tamamen boşaldıysa silinir.
function Get-TempItems([string]$Dir, [System.Collections.ArrayList]$Files, [System.Collections.ArrayList]$Dirs) {
    foreach ($i in @(Get-ChildItem -LiteralPath $Dir -Force -ErrorAction SilentlyContinue)) {
        if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($i.PSIsContainer) { [void]$Dirs.Add($i); Get-TempItems $i.FullName $Files $Dirs }
        else { [void]$Files.Add($i) }
    }
}
function Invoke-CleanTemp {
    if (-not (Show-Confirm 'Geçici dosyalar silinsin mi?' "Kullanıcı ve Windows Temp klasörlerindeki 1 günden eski dosyalar silinir; kullanımda olanlar atlanır, boşalan klasörler kaldırılır.`n`nBu işlem geri alınamaz ama silinenler zaten geçici dosyalardır." 'Temizle')) { return }
    Set-Busy $true 'Geçici dosyalar temizleniyor...'
    $n = 0; $bytes = [long]0; $cut = (Get-Date).AddDays(-1)
    foreach ($root in @($env:TEMP, (Join-Path $env:SystemRoot 'Temp'))) {
        if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
        $files = New-Object System.Collections.ArrayList; $dirs = New-Object System.Collections.ArrayList
        Get-TempItems $root $files $dirs
        foreach ($f in $files) {
            if ($f.LastWriteTime -ge $cut) { continue }
            try { $len = $f.Length; Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $n++; $bytes += $len } catch { }
        }
        foreach ($d in ($dirs | Sort-Object { $_.FullName.Length } -Descending)) {
            if (-not @(Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue).Count) {
                try { Remove-Item -LiteralPath $d.FullName -Force -ErrorAction Stop } catch { }
            }
        }
    }
    $mb = [math]::Round($bytes / 1MB)
    Log "Geçici dosya temizliği: $n dosya, $mb MB."
    Invoke-Rescan -Quiet -KeepPending
    Show-Toast "$n dosya silindi, $mb MB yer açıldı." 'good'
}

function Add-ToolCard([string]$Title, [string]$Desc, [string]$Btn, [string]$Action) {
    $c = New-Fragment @'
<Border __NS__ CornerRadius="12" Padding="18,16" Margin="0,0,10,10" Background="{DynamicResource Card}" BorderThickness="1" BorderBrush="{DynamicResource Line}">
  <Grid>
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>
    <TextBlock x:Name="T" FontWeight="SemiBold" FontSize="14" Foreground="{DynamicResource Text}"/>
    <TextBlock x:Name="D" Grid.Row="1" Foreground="{DynamicResource Sub}" FontSize="12.5" TextWrapping="Wrap" Margin="0,5,0,14" LineHeight="18"/>
    <Button x:Name="B" Grid.Row="2" Style="{DynamicResource BtnSecondary}" HorizontalAlignment="Left" Padding="16,7"/>
  </Grid>
</Border>
'@
    $c.FindName('T').Text = $Title
    $c.FindName('D').Text = $Desc
    $b = $c.FindName('B'); $b.Content = $Btn; $b.Tag = $Action
    $b.Add_Click({ $tag = $this.Tag; Invoke-Safe { Invoke-Fix $tag } })
    [void](El 'ToolList').Children.Add($c)
}
Add-ToolCard 'Geçici dosyaları temizle' 'Disk alanı açar.' 'Temizle' 'temp'
Add-ToolCard 'Başlangıç programları' 'Windows ile açılan programları yönet.' 'Başlangıç ayarlarını aç' 'startup'
Add-ToolCard 'Ekran kartı sürücüsü' 'Resmi sürücü sayfasını açar.' 'Sürücü sayfasını aç' 'driver'
Add-ToolCard 'Yenileme hızı' 'En yüksek Hz seçili olsun.' 'Ekran ayarlarını aç' 'display'

# ════════════════════════ Oyunlar ════════════════════════
function Render-Games {
    $list = El 'GamesList'; $list.Children.Clear()
    $on = [bool]$State.GamesEnabled
    (El 'GamesOff').Visibility = if ($on) { 'Collapsed' } else { 'Visible' }
    (El 'GamesBar').Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
    if (-not $on) { return }
    $games = @($script:Sys.Games)
    $inst = @($games | Where-Object { $_.Installed })
    if (-not $inst.Count) {
        $e = New-Fragment @'
<Border __NS__ CornerRadius="12" Padding="22,20" Background="{DynamicResource Card}" BorderThickness="1" BorderBrush="{DynamicResource Line}">
  <StackPanel>
    <TextBlock Text="Henüz oyun yok" FontSize="15" FontWeight="SemiBold" Foreground="{DynamicResource Text}"/>
    <TextBlock Text="&quot;Oyun ekle&quot; ile oyununu seç." Foreground="{DynamicResource Sub}" FontSize="13" TextWrapping="Wrap" Margin="0,6,0,0"/>
  </StackPanel>
</Border>
'@
        [void]$list.Children.Add($e)
    }
    foreach ($g in $inst) {
        $c = New-Fragment @'
<Border __NS__ CornerRadius="12" Padding="20,18" Margin="0,0,0,10" Background="{DynamicResource Card}" BorderThickness="1" BorderBrush="{DynamicResource Line}">
  <Grid>
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="Auto"/>
      <ColumnDefinition Width="*"/>
      <ColumnDefinition Width="Auto"/>
    </Grid.ColumnDefinitions>
    <Border x:Name="Tile" Width="56" Height="56" CornerRadius="12" VerticalAlignment="Top">
      <TextBlock x:Name="Abbr" Foreground="White" FontWeight="Bold" FontSize="14" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel Grid.Column="1" Margin="16,0,16,0">
      <StackPanel Orientation="Horizontal">
        <TextBlock x:Name="N" FontSize="16" FontWeight="SemiBold" Foreground="{DynamicResource Text}" VerticalAlignment="Center"/>
        <Border x:Name="MediaB" CornerRadius="10" Padding="9,2" Margin="10,0,0,0" VerticalAlignment="Center">
          <TextBlock x:Name="Media" FontSize="11" FontWeight="SemiBold"/>
        </Border>
      </StackPanel>
      <TextBlock x:Name="P" Foreground="{DynamicResource Muted}" FontSize="12" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
      <TextBlock x:Name="Tips" Foreground="{DynamicResource Sub}" FontSize="13" TextWrapping="Wrap" Margin="0,10,0,0" LineHeight="20"/>
    </StackPanel>
    <StackPanel Grid.Column="2" VerticalAlignment="Top">
      <Button x:Name="Play" Style="{DynamicResource BtnPrimary}" Content="Oyunu başlat" MinWidth="150" Visibility="Collapsed"/>
      <Button x:Name="Folder" Style="{DynamicResource BtnSecondary}" Content="Klasörü aç" MinWidth="150" Margin="0,8,0,0"/>
      <Button x:Name="Remove" Style="{DynamicResource BtnSecondary}" Content="Listeden kaldır" MinWidth="150" Margin="0,8,0,0" Visibility="Collapsed"/>
    </StackPanel>
  </Grid>
</Border>
'@
        $c.FindName('Tile').Background = Br $g.Def.Renk
        $c.FindName('Abbr').Text = $g.Def.Kisa
        $c.FindName('N').Text = $g.Def.Name
        $c.FindName('P').Text = $(if ($g.Path) { $g.Path } else { 'Kurulum yeri okunamadı' })
        $mb = $c.FindName('MediaB'); $mt = $c.FindName('Media')
        switch ($g.Media) {
            'SSD'   { $mt.Text = 'SSD'; $mb.Background = Br '#163326'; $mt.Foreground = Br '#3DD68C' }
            'HDD'   { $mt.Text = 'HDD · SSD''ye taşımayı düşün'; $mb.Background = Br '#3A2E14'; $mt.Foreground = Br '#FFB547' }
            default { $mt.Text = 'Disk türü bilinmiyor'; $mb.Background = Br '#232838'; $mt.Foreground = Br '#A3ABBC' }
        }
        $tp = $c.FindName('Tips')
        if (@($g.Def.Tips).Count) { $tp.Text = (($g.Def.Tips | ForEach-Object { "•  $_" }) -join "`n") } else { $tp.Visibility = 'Collapsed' }
        if ($g.Def.Custom) {
            $rb = $c.FindName('Remove'); $rb.Tag = $g.Def.Exe; $rb.Visibility = 'Visible'
            $rb.Add_Click({ Invoke-Safe { Remove-CustomGame $this.Tag } })
        }
        if ($g.Launch) {
            $pb = $c.FindName('Play'); $pb.Tag = $g.Launch; $pb.Visibility = 'Visible'
            $pb.Add_Click({ Open-Link $this.Tag; Show-Toast 'Oyun açılıyor.' 'good' })
        }
        $fb = $c.FindName('Folder')
        if ($g.Path -and (Test-Path -LiteralPath $g.Path)) { $fb.Tag = $g.Path; $fb.Add_Click({ Open-Link $this.Tag }) }
        else { $fb.IsEnabled = $false }
        [void]$list.Children.Add($c)
    }
}

# Oyunlar bölümünü aç/kapat (kapalıyken oyun klasörlerine hiç bakılmaz)
function Set-GamesEnabled([bool]$On) {
    $State.GamesEnabled = $On; Save-State
    if ($On) { Start-AsyncScan }
    else { $script:Sys.Games = @(); Render-Home; Render-Games }
}

# Oyun ekle: kullanıcı oyunun .exe dosyasını seçer
function Add-CustomGame {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Oyununu seç'
    $dlg.Filter = 'Oyun (*.exe)|*.exe'
    if (-not $dlg.ShowDialog($script:Win)) { return }
    $exe = $dlg.FileName
    if (@($State.CustomGames | Where-Object { $_.Exe -eq $exe }).Count) { Show-Toast 'Bu oyun zaten listede.' 'warn'; return }
    $name = ''
    try { $name = "$((Get-Item -LiteralPath $exe).VersionInfo.ProductName)".Trim() } catch { }
    if (-not $name -or $name.Length -gt 40) { $name = [IO.Path]::GetFileNameWithoutExtension($exe) }
    $cg = @{ Name = $name; Exe = $exe }
    $State.CustomGames = @($State.CustomGames) + $cg; Save-State
    $script:Sys.Games = @($script:Sys.Games) + (New-CustomGame $cg)
    Render-Games; Render-Home
    Show-Toast "$name eklendi." 'good'
}
function Remove-CustomGame([string]$Exe) {
    $State.CustomGames = @($State.CustomGames | Where-Object { $_.Exe -ne $Exe }); Save-State
    $script:Sys.Games = @($script:Sys.Games | Where-Object { -not ($_.Def.Custom -and $_.Def.Exe -eq $Exe) })
    Render-Games; Render-Home
}

# ════════════════════════ Yedek ve geri al ════════════════════════
function Add-BackupRow([string]$Title, [string]$Detail) {
    $c = New-Fragment @'
<Border __NS__ CornerRadius="10" Padding="16,12" Margin="0,0,0,8" Background="{DynamicResource Card}" BorderThickness="1" BorderBrush="{DynamicResource Line}">
  <StackPanel>
    <TextBlock x:Name="T" FontWeight="SemiBold" FontSize="13.5" Foreground="{DynamicResource Text}"/>
    <TextBlock x:Name="D" Foreground="{DynamicResource Sub}" FontSize="12" FontFamily="Consolas" TextWrapping="Wrap" Margin="0,4,0,0"/>
  </StackPanel>
</Border>
'@
    $c.FindName('T').Text = $Title
    $c.FindName('D').Text = $Detail
    [void](El 'BackupList').Children.Add($c)
}

function Refresh-Backup {
    $list = El 'BackupList'; $list.Children.Clear()
    $any = $false
    if ($State.PowerScheme) {
        $any = $true
        Add-BackupRow 'Nihai Performans güç planı' "Önceki güç planı: $($State.PowerScheme) (geri alınınca bu plana dönülür)"
    }
    foreach ($k in ($State.Registry.Keys | Sort-Object)) {
        $any = $true
        $r = $State.Registry[$k]
        $owner = if ($KeyOwner.ContainsKey($k)) { $KeyOwner[$k] } else { 'Kayıt defteri' }
        $prev = if ($r.Exists) { "önceki değer: $($r.Value)" } else { 'önceden yoktu, geri alınınca silinir' }
        Add-BackupRow $owner "$($k.Replace('|', ' → '))`n$prev"
    }
    if (-not $any) { Add-BackupRow 'Şu an geri alınacak bir değişiklik yok' 'ClearFrame bu bilgisayarda henüz bir ayar değiştirmedi.' }
    (El 'BtnUndoAll').IsEnabled = $any
}

function Invoke-UndoAll {
    if (-not (Show-Confirm 'Tüm değişiklikler geri alınsın mı?' "ClearFrame'in bu bilgisayarda değiştirdiği her ayar eski değerine döndürülecek. Bazı ayarlar yeniden başlatınca tam etkinleşir." 'Tümünü geri al' -Danger)) { return }
    Set-Busy $true 'Değişiklikler geri alınıyor...'
    $failed = @()
    foreach ($k in @($State.Registry.Keys)) {
        try { Restore-Reg $k $State.Registry[$k]; $State.Registry.Remove($k); Save-State; Log "Geri alındı: $k" }
        catch { $failed += $k; Log "Geri alınamadı: $k ($($_.Exception.Message))" }
    }
    $guc = $Tweaks | Where-Object { $_.Id -eq 'guc' } | Select-Object -First 1
    try { if ($guc -and (& $guc.GeriAl)) { Save-State; Log 'Eski güç planına dönüldü.' } }
    catch { $failed += 'Güç planı'; Log "Güç planı geri alınamadı: $($_.Exception.Message)" }
    Invoke-Rescan -Quiet
    Refresh-Backup
    if ($failed.Count) { Show-Toast "$($failed.Count) değer geri alınamadı; bunlar yedekte duruyor, tekrar deneyebilirsin." 'bad' }
    else { Show-Toast 'Tüm değişiklikler geri alındı.' 'good' }
}

# ════════════════════════ Hakkında ════════════════════════
foreach ($k in $Weights.Keys) {
    $row = New-Fragment @'
<Grid __NS__ Margin="0,3">
  <Grid.ColumnDefinitions>
    <ColumnDefinition Width="*"/>
    <ColumnDefinition Width="Auto"/>
  </Grid.ColumnDefinitions>
  <TextBlock x:Name="K" Foreground="{DynamicResource Sub}" FontSize="12.5"/>
  <TextBlock x:Name="V" Grid.Column="1" Foreground="{DynamicResource Text}" FontSize="12.5" FontWeight="SemiBold"/>
</Grid>
'@
    $row.FindName('K').Text = $k
    $row.FindName('V').Text = "−$($Weights[$k])"
    [void](El 'WeightList').Children.Add($row)
}


function Get-SupportReport {
    $s = $script:Sys
    $active = @($Tweaks | Where-Object { $script:Cur[$_.Id] } | ForEach-Object { $_.Ad })
    $games  = @($s.Games | Where-Object { $_.Installed } | ForEach-Object { "$($_.Def.Name) ($($_.Media))" })
    return (@(
        "ClearFrame $AppVersion destek raporu · $(Get-Date -Format 'dd.MM.yyyy HH:mm')",
        "Windows: $OsName (build $OsBuild)",
        "İşlemci: $($s.Cpu)",
        "Ekran kartı: $($s.GpuAll) · sürücü $($s.GpuDriver)",
        "RAM: $($s.RamGB) GB · $($s.RamSpeed) MT/s · $($s.RamCount) modül",
        "Ekran: $($s.Res) · $($s.Hz) Hz (en fazla $($s.HzMax) Hz)",
        "Güç planı: $($s.PlanName)",
        "Bellek Bütünlüğü: $(if ($s.Hvci) { 'açık' } else { 'kapalı' }) · Dizüstü: $(if ($s.Laptop) { 'evet' } else { 'hayır' })",
        "Etkin ayarlar: $(if ($active.Count) { $active -join ', ' } else { 'yok' })",
        "Bulunan oyunlar: $(if ($games.Count) { $games -join ', ' } else { 'yok' })",
        "Yedekteki kayıt sayısı: $($State.Registry.Count)"
    ) -join "`r`n")
}

# ════════════════════════ Sürücüler ════════════════════════
# Resmi indirme sayfaları (yalnızca üreticinin kendi sitesi). Siteden dosya indirilmez, sayfa açılır.
$DriverVendors = @(
    @{ Rx = 'NVIDIA';                          Name = 'NVIDIA';   Url = 'https://www.nvidia.com/Download/index.aspx' }
    @{ Rx = 'Realtek';                         Name = 'Realtek';  Url = 'https://www.realtek.com/Download' }
    @{ Rx = '\bAMD\b|Advanced Micro|Radeon';   Name = 'AMD';      Url = 'https://www.amd.com/en/support/download/drivers.html' }
    @{ Rx = 'Intel';                           Name = 'Intel';    Url = 'https://www.intel.com/content/www/us/en/download-center/home.html' }
)
$BoardVendors = @(
    @{ Rx = 'ASUS';                  Name = 'ASUS';     Url = 'https://www.asus.com/support/download-center/' }
    @{ Rx = '\bMSI\b|Micro-Star';        Name = 'MSI';      Url = 'https://www.msi.com/support/download/' }
    @{ Rx = 'GIGABYTE';              Name = 'Gigabyte'; Url = 'https://www.gigabyte.com/Support' }
    @{ Rx = 'ASRock';                Name = 'ASRock';   Url = 'https://www.asrock.com/support/index.asp' }
)

# Aygıtın üreticisini (ve resmi sayfasını) bulur
function Get-DriverVendor([string]$Text) {
    foreach ($v in $DriverVendors) { if ($Text -match $v.Rx) { return $v } }
    return $null
}

# Kurulu donanım sürücülerini listeler (arka planda çalışır). Windows'un genel sürücüleri atlanır.
function Get-DriverList {
    $order = @{ DISPLAY = 1; NET = 2; MEDIA = 3; BLUETOOTH = 4; SYSTEM = 5; HDC = 6; SCSIADAPTER = 6; USB = 7 }
    $skip  = 'WAN Miniport|Virtual|Kernel Debug|Loopback|Bridge|Root Hub|Composite|Generic|Enumerator|Standard|Standart|Remote|Hyper-V|Basic|Microsoft|Miniport|Compliant'
    $seen  = @{}
    $out   = @()
    foreach ($d in @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue)) {
        $cls = "$($d.DeviceClass)".ToUpperInvariant()
        if (-not $order.ContainsKey($cls) -or -not $d.DeviceName -or -not $d.DeviceID) { continue }
        $bus = ($d.DeviceID -split '\\')[0].ToUpperInvariant()
        $name = ("$($d.DeviceName)" -replace '\((R|TM)\)', '').Trim()
        $maker = "$($d.Manufacturer)"
        # Windows'a ait genel sürücüleri atla (Realtek ses gibi Microsoft imzalı olsa da gerçek donanımlar kalır)
        if ($name -match $skip -and $name -notmatch 'Realtek') { continue }
        if ($bus -notin 'PCI', 'HDAUDIO', 'ACPI', 'USB') { continue }
        if ($cls -in 'USB', 'MEDIA' -and $bus -eq 'USB') { continue }
        # Çipset (sistem) sınıfında yalnızca tanınan üreticilerin gerçek sürücüleri
        if ($cls -eq 'SYSTEM' -and "$maker $name" -notmatch 'AMD|Advanced Micro|Intel|NVIDIA|Realtek') { continue }
        if ($cls -in 'HDC', 'SCSIADAPTER' -and $maker -match '^\(|Standard|Microsoft|Xbox') { continue }
        $key = "$name|$($d.DriverVersion)"
        if ($seen[$key]) { continue }
        $seen[$key] = $true
        $ids = @($d.HardWareID | Where-Object { $_ } | ForEach-Object { "$_".ToLowerInvariant() })
        $out += [pscustomobject]@{
            Name = $name; Maker = $maker; Ver = "$($d.DriverVersion)"; Date = $d.DriverDate
            Ord = $order[$cls]; HwIds = $ids; Update = $null
        }
    }
    @($out | Sort-Object Ord, Name)
}

# Windows Update'te bekleyen sürücü güncellemelerini arar (arka planda çalışır; yarım dakikadan uzun sürebilir)
function Find-DriverUpdates {
    $s = New-Object -ComObject Microsoft.Update.Session
    $found = $s.CreateUpdateSearcher().Search("IsInstalled=0 and Type='Driver' and IsHidden=0")
    $out = @()
    foreach ($u in $found.Updates) {
        $ver = ''
        if ("$($u.Title)" -match '(\d+(\.\d+){2,3})') { $ver = $Matches[1] }
        $dt = $null; try { $dt = [datetime]$u.DriverVerDate } catch { }
        $out += [pscustomobject]@{
            Id = "$($u.Identity.UpdateID)"; Title = "$($u.Title)"; Model = "$($u.DriverModel)"
            HwId = "$($u.DriverHardwareID)".ToLowerInvariant(); Ver = $ver; Date = $dt
        }
    }
    $out
}

# Aygıt kimliği güncellemeninkiyle eşleşiyor mu? (sürüm/alt model ekleri yok sayılır)
function Test-DriverMatch($Dev, $Upd) {
    if (-not $Upd.HwId) { return $false }
    $rx = '^(pci\\ven_\w+&dev_\w+|usb\\vid_\w+&pid_\w+)'
    $u = if ($Upd.HwId -match $rx) { $Matches[1] } else { $Upd.HwId }
    foreach ($h in $Dev.HwIds) {
        $n = if ($h -match $rx) { $Matches[1] } else { $h }
        if ($n -eq $u) { return $true }
    }
    return $false
}

$script:Drv = @{ List = @(); Updates = $null; Board = ''; Failed = $false }
$script:DrvBusy = $false
$script:DrvScanned = $false

# Sürücüleri okur, ardından yeni sürümleri arar. Pencere donmaz; durum yazısı sayfanın üstünde görünür.
function Start-DriverScan {
    if ($script:DrvBusy) { return }
    $script:DrvBusy = $true; $script:DrvScanned = $true
    $script:Drv.Updates = $null; $script:Drv.Failed = $false
    (El 'BtnDrvScan').IsEnabled = $false
    (El 'BtnDrvAll').Visibility = 'Collapsed'
    (El 'DrvBar').Visibility = 'Visible'
    (El 'DrvStatus').Text = 'Sürücüler okunuyor...'
    # Windows Update takılırsa sayfa sonsuza dek beklemesin
    $script:DrvSearchTimer = New-Object Windows.Threading.DispatcherTimer
    $script:DrvSearchTimer.Interval = [TimeSpan]::FromMinutes(4)
    $script:DrvSearchTimer.Add_Tick({
        $script:DrvSearchTimer.Stop()
        if ($script:DrvBusy) { Stop-DriverScan }
    })
    try {
    Invoke-Async -Funcs 'Get-DriverList' -Work {
        @{ List = @(Get-DriverList); Board = "$((Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue).Manufacturer)" }
    } -Done {
        param($res)
        $r = if ($res) { @($res)[0] } else { $null }
        $script:Drv.List  = if ($r) { @($r.List) } else { @() }
        $script:Drv.Board = if ($r) { "$($r.Board)" } else { '' }
        Render-Drivers
        (El 'DrvStatus').Text = 'Yeni sürümler aranıyor (1-2 dakika sürebilir)...'
        $script:DrvSearchTimer.Start()
        Invoke-Async -Funcs 'Find-DriverUpdates' -Work {
            try { @(Find-DriverUpdates) } catch { 'ERR' }
        } -Done {
            param($res2)
            $script:DrvSearchTimer.Stop()
            $script:DrvBusy = $false
            (El 'BtnDrvScan').IsEnabled = $true
            (El 'DrvBar').Visibility = 'Collapsed'
            $all = @($res2)
            $script:Drv.Failed  = ($all -contains 'ERR')
            $script:Drv.Updates = @($all | Where-Object { $_ -isnot [string] -and $_.Id })
            foreach ($d in $script:Drv.List) {
                $d.Update = $script:Drv.Updates | Where-Object { Test-DriverMatch $d $_ } | Select-Object -First 1
            }
            Render-Drivers
            Log ('Sürücüler tarandı ({0:HH:mm}): {1} aygıt, {2} güncelleme.' -f (Get-Date), $script:Drv.List.Count, $script:Drv.Updates.Count)
        }
    }
    } catch { Stop-DriverScan }
}

# Tarama yarıda kaldıysa (hata ya da zaman aşımı) sayfayı kullanılabilir hale getirir
function Stop-DriverScan {
    $script:DrvBusy = $false
    $script:Drv.Failed = $true
    if ($null -eq $script:Drv.Updates) { $script:Drv.Updates = @() }
    (El 'BtnDrvScan').IsEnabled = $true
    (El 'DrvBar').Visibility = 'Collapsed'
    Render-Drivers
}


# Sürücü listesini ve durum yazısını ekrana basar
function Render-Drivers {
    $list = El 'DrvList'; $list.Children.Clear()
    $board = El 'DrvBoard'; $board.Children.Clear()
    $ups = $script:Drv.Updates
    $bv = $null
    foreach ($v in $BoardVendors) { if ($script:Drv.Board -match $v.Rx) { $bv = $v; break } }
    if ($bv) {
        $c = New-Fragment @'
<Border __NS__ CornerRadius="12" Padding="20,14" Background="{DynamicResource Card}" BorderThickness="1" BorderBrush="{DynamicResource Line}">
  <Grid>
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="*"/>
      <ColumnDefinition Width="Auto"/>
    </Grid.ColumnDefinitions>
    <TextBlock x:Name="T" FontSize="14" FontWeight="SemiBold" Foreground="{DynamicResource Text}" VerticalAlignment="Center"/>
    <Button x:Name="B" Grid.Column="1" Style="{DynamicResource BtnSecondary}" Content="Anakart sürücüleri"/>
  </Grid>
</Border>
'@
        $c.FindName('T').Text = "Anakart: $($bv.Name)"
        $b = $c.FindName('B'); $b.Tag = $bv.Url
        $b.Add_Click({ Open-Link $this.Tag; Show-Toast 'Üreticinin sayfası açıldı.' 'good' })
        [void]$board.Children.Add($c)
    }
    $withUpd = @($script:Drv.List | Where-Object { $_.Update })
    $matchedIds = @($withUpd | ForEach-Object { $_.Update.Id })
    $extra = @(if ($ups) { $ups | Where-Object { $matchedIds -notcontains $_.Id } })
    $n = $withUpd.Count + $extra.Count
    $allBtn = El 'BtnDrvAll'
    if ($script:DrvBusy) { }
    elseif ($script:Drv.Failed -and -not $ups.Count) { (El 'DrvStatus').Text = 'Windows Update''e ulaşılamadı. Biraz sonra tekrar dene.' }
    elseif ($n -gt 0) { (El 'DrvStatus').Text = "$n sürücünün yeni sürümü var." }
    else { (El 'DrvStatus').Text = 'Sürücülerin güncel.' }
    $allBtn.Visibility = if ($n -gt 0 -and -not $script:DrvBusy) { 'Visible' } else { 'Collapsed' }
    $allBtn.Tag = @($withUpd | ForEach-Object { $_.Update.Id }) + @($extra | ForEach-Object { $_.Id })

    $rows = @($script:Drv.List | ForEach-Object { @{ Name = $_.Name; Ver = $_.Ver; Date = $_.Date; Upd = $_.Update; Vendor = (Get-DriverVendor "$($_.Maker) $($_.Name)") } })
    $rows += @($extra | ForEach-Object { @{ Name = $_.Model; Ver = ''; Date = $null; Upd = $_; Vendor = (Get-DriverVendor "$($_.Title) $($_.Model)") } })
    foreach ($r in $rows) {
        $c = New-Fragment @'
<Border __NS__ CornerRadius="10" Padding="18,13" Margin="0,0,0,8" Background="{DynamicResource Card}" BorderThickness="1" BorderBrush="{DynamicResource Line}">
  <Grid>
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="*"/>
      <ColumnDefinition Width="Auto"/>
    </Grid.ColumnDefinitions>
    <StackPanel VerticalAlignment="Center">
      <StackPanel Orientation="Horizontal">
        <TextBlock x:Name="N" FontSize="14" FontWeight="SemiBold" Foreground="{DynamicResource Text}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" MaxWidth="330"/>
        <Border x:Name="PillB" CornerRadius="10" Padding="9,2" Margin="10,0,0,0" VerticalAlignment="Center">
          <TextBlock x:Name="Pill" FontSize="11" FontWeight="SemiBold"/>
        </Border>
      </StackPanel>
      <TextBlock x:Name="D" Foreground="{DynamicResource Muted}" FontSize="12" Margin="0,3,0,0"/>
    </StackPanel>
    <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
      <Button x:Name="Upd" Style="{DynamicResource BtnPrimary}" Content="Güncelle" Visibility="Collapsed" Margin="10,0,0,0"/>
      <Button x:Name="Site" Style="{DynamicResource BtnSecondary}" Content="Üreticinin sitesi" Visibility="Collapsed" Margin="8,0,0,0"/>
    </StackPanel>
  </Grid>
</Border>
'@
        $c.FindName('N').Text = $r.Name
        $d = @()
        if ($r.Ver)  { $d += "Sürüm $($r.Ver)" }
        if ($r.Date) { $d += ([datetime]$r.Date).ToString('dd.MM.yyyy') }
        $c.FindName('D').Text = ($d -join '  ·  ')
        if (-not $d.Count) { $c.FindName('D').Visibility = 'Collapsed' }
        $pb = $c.FindName('PillB'); $pt = $c.FindName('Pill')
        if ($r.Upd) {
            $u = $r.Upd
            $when = if ($u.Date) { ([datetime]$u.Date).ToString('dd.MM.yyyy') } else { '' }
            $what = if ($u.Ver -and $when) { "$($u.Ver) ($when)" } elseif ($u.Ver) { $u.Ver } elseif ($when) { $when } else { '' }
            $pt.Text = $(if ($what) { "Yeni sürüm: $what" } else { 'Yeni sürüm var' }); $pb.Background = Br '#3A2E14'; $pt.Foreground = Br '#FFB547'
            $ub = $c.FindName('Upd'); $ub.Tag = $u.Id; $ub.Visibility = 'Visible'
            $ub.Add_Click({ Invoke-DriverUpdate @($this.Tag) })
        }
        elseif ($null -eq $ups) { $pt.Text = 'Denetleniyor...'; $pb.Background = Br '#232838'; $pt.Foreground = Br '#A3ABBC' }
        elseif ($script:Drv.Failed) { $pt.Text = 'Denetlenemedi'; $pb.Background = Br '#232838'; $pt.Foreground = Br '#A3ABBC' }
        else { $pt.Text = 'Güncel'; $pb.Background = Br '#163326'; $pt.Foreground = Br '#3DD68C' }
        if ($r.Vendor) {
            $sb = $c.FindName('Site'); $sb.Tag = $r.Vendor.Url; $sb.Visibility = 'Visible'
            $sb.Add_Click({ Open-Link $this.Tag; Show-Toast 'Üreticinin sayfası açıldı.' 'good' })
        }
        [void]$list.Children.Add($c)
    }
    if (-not $rows.Count -and -not $script:DrvBusy) {
        $e = New-Fragment @'
<Border __NS__ CornerRadius="12" Padding="22,20" Background="{DynamicResource Card}" BorderThickness="1" BorderBrush="{DynamicResource Line}">
  <TextBlock Text="Listelenecek sürücü bulunamadı." Foreground="{DynamicResource Sub}" FontSize="13"/>
</Border>
'@
        [void]$list.Children.Add($e)
    }
}

# Onay + geri yükleme noktası, sonra arka planda indirip kurar (yalnızca Windows Update, Microsoft imzalı)
function Invoke-DriverUpdate([string[]]$Ids) {
    $Ids = @($Ids | Where-Object { $_ })
    if (-not $Ids.Count -or $script:DrvBusy) { return }
    $script:DrvGo = $false
    Invoke-Safe {
        if (Show-Confirm 'Sürücüler güncellensin mi?' "$($Ids.Count) sürücü güncellenecek. Önce bilgisayarına bir güvenlik noktası kaydedilir. Bitince yeniden başlatman gerekebilir." 'Güncelle') {
            $script:DrvGo = $true
        }
    }
    if ($script:DrvGo) { Start-DriverInstall $Ids }
}

function Start-DriverInstall([string[]]$Ids) {
    $script:Working = $true
    $script:DrvBusy = $true
    $script:DrvProg = [hashtable]::Synchronized(@{ Text = 'Sürücüler hazırlanıyor...' })
    Set-Busy $true $script:DrvProg.Text
    $script:DrvTimer = New-Object Windows.Threading.DispatcherTimer
    $script:DrvTimer.Interval = [TimeSpan]::FromMilliseconds(300)
    $script:DrvTimer.Add_Tick({ (El 'BusyText').Text = $script:DrvProg.Text })
    $script:DrvTimer.Start()
    try {
    Invoke-Async -Vars @{ Ids = $Ids; Prog = $script:DrvProg } -Work {
        $res = @{ Ok = 0; Fail = 0; Reboot = $false }
        $Prog.Text = 'Güvenlik noktası kaydediliyor...'
        try { Checkpoint-Computer -Description 'ClearFrame' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningAction SilentlyContinue } catch { }
        try {
            $s = New-Object -ComObject Microsoft.Update.Session
            $found = $s.CreateUpdateSearcher().Search("IsInstalled=0 and Type='Driver' and IsHidden=0")
            $todo = @($found.Updates | Where-Object { $Ids -contains $_.Identity.UpdateID })
            $i = 0
            foreach ($u in $todo) {
                $i++
                try {
                    $Prog.Text = "Sürücü $i/$($todo.Count) indiriliyor..."
                    if (-not $u.EulaAccepted) { $u.AcceptEula() }
                    $c = New-Object -ComObject Microsoft.Update.UpdateColl
                    [void]$c.Add($u)
                    $dl = $s.CreateUpdateDownloader(); $dl.Updates = $c
                    if ($dl.Download().ResultCode -ne 2) { $res.Fail++; continue }
                    $Prog.Text = "Sürücü $i/$($todo.Count) kuruluyor..."
                    $in = $s.CreateUpdateInstaller(); $in.Updates = $c; $in.ForceQuiet = $true
                    $ir = $in.Install()
                    if ($ir.ResultCode -eq 2) { $res.Ok++ } else { $res.Fail++ }
                    if ($ir.RebootRequired) { $res.Reboot = $true }
                } catch { $res.Fail++ }
            }
            if (-not $todo.Count) { $res.Fail = $Ids.Count }
        } catch { $res.Fail = $Ids.Count }
        $res
    } -Done {
        param($res)
        $script:DrvTimer.Stop()
        $r = if ($res) { @($res)[0] } else { @{ Ok = 0; Fail = 1; Reboot = $false } }
        $script:DrvBusy = $false
        $script:Working = $false
        Set-Busy $false
        Log "Sürücü güncelleme: $($r.Ok) başarılı, $($r.Fail) başarısız."
        if ($r.Ok -gt 0 -and $r.Reboot) { Show-Toast 'Sürücüler güncellendi. Bilgisayarı yeniden başlatman gerekiyor.' 'warn' }
        elseif ($r.Ok -gt 0 -and $r.Fail -eq 0) { Show-Toast 'Sürücüler güncellendi.' 'good' }
        elseif ($r.Ok -gt 0) { Show-Toast "$($r.Ok) sürücü güncellendi, $($r.Fail) tanesi olmadı." 'warn' }
        else { Show-Toast 'Sürücüler güncellenemedi. Biraz sonra tekrar dene.' 'bad' }
        Start-DriverScan
    }
    } catch {
        $script:DrvTimer.Stop(); $script:DrvBusy = $false; $script:Working = $false; Set-Busy $false
        Show-Toast 'Sürücüler güncellenemedi.' 'bad'
    }
}


# ════════════════════════ Gezinme ve olaylar ════════════════════════
$Pages = @{
    home    = @('PageHome',    'Genel bakış',      'Tara, gör, düzelt.')
    opt     = @('PageOpt',     'Optimizasyon',     'Ayarları aç ya da kapat.')
    games   = @('PageGames',   'Oyunlar',          'Kurulu oyunların ve diskleri.')
    drivers = @('PageDrivers', 'Sürücüler',        'Sürücülerin güncel mi, bak.')
    restore = @('PageRestore', 'Yedek ve geri al', 'Yapılan değişiklikler.')
    about   = @('PageAbout',   'Hakkında',         '')
}
function Show-Page([string]$Key) {
    foreach ($p in $Pages.Values) { (El $p[0]).Visibility = 'Collapsed' }
    $p = $Pages[$Key]
    $el = El $p[0]
    $el.Visibility = 'Visible'
    (El 'PageTitle').Text = $p[1]
    (El 'PageSub').Text = $p[2]
    if ($Key -eq 'restore') { Refresh-Backup }
    # Sürücü taraması yalnızca sayfa ilk açılınca başlar (açılışı yavaşlatmaz)
    if ($Key -eq 'drivers' -and -not $script:DrvScanned) { Start-DriverScan }
    $anim = New-Object Windows.Media.Animation.DoubleAnimation([double]0, [double]1, (New-Object Windows.Duration([TimeSpan]::FromMilliseconds(180))))
    $el.BeginAnimation([Windows.UIElement]::OpacityProperty, $anim)
}
(El 'NavHome').Add_Checked({ Show-Page 'home' })
(El 'NavOpt').Add_Checked({ Show-Page 'opt' })
(El 'NavGames').Add_Checked({ Show-Page 'games' })
(El 'NavDrivers').Add_Checked({ Show-Page 'drivers' })
(El 'NavRestore').Add_Checked({ Show-Page 'restore' })
(El 'BtnDrvScan').Add_Click({ Start-DriverScan })
(El 'BtnDrvAll').Add_Click({ Invoke-DriverUpdate @((El 'BtnDrvAll').Tag) })
(El 'NavAbout').Add_Checked({ Show-Page 'about' })

(El 'BtnRescan').Add_Click({ Invoke-Safe { Invoke-Rescan -KeepPending } })
(El 'BtnRecommended').Add_Click({
    Invoke-Safe {
        $todo = @($Tweaks | Where-Object { $_.Oneri -and -not $script:Cur[$_.Id] })
        if (-not $todo.Count) { Show-Toast 'Önerilen ayarların hepsi zaten etkin.' 'good'; return }
        Invoke-Changes $todo @()
    }
})
(El 'BtnApplyPending').Add_Click({ Invoke-Safe { $p = Get-Pending; Invoke-Changes $p.On $p.Off } })
(El 'BtnDiscard').Add_Click({ Invoke-Safe { Refresh-Tweaks } })
(El 'BtnGamesOn').Add_Click({ Invoke-Safe { Set-GamesEnabled $true } })
(El 'BtnGamesOff').Add_Click({ Invoke-Safe { Set-GamesEnabled $false } })
(El 'BtnAddGame').Add_Click({ Invoke-Safe { Add-CustomGame } })
# Tümünü aç: sorun çıkarabilecekleri tek tek uyararak sor. "Sadece güvenliler" seçilirse onlar kapalı kalır.
(El 'BtnAllOn').Add_Click({ Invoke-Safe {
    $risky = @($Tweaks | Where-Object { $_.Uyari -and -not $script:Cards[$_.Id].Sw.IsChecked })
    $all = $true
    if ($risky.Count) {
        $list = ($risky | ForEach-Object { "•  $($_.Ad): $($_.Uyari)" }) -join "`n"
        $all = Show-Confirm 'Bazı ayarlar sorun çıkarabilir' "$list`n`nBunları da açayım mı?" 'Hepsini aç' -CancelText 'Sadece güvenliler'
    }
    foreach ($t in $Tweaks) { if ($all -or -not $t.Uyari) { $script:Cards[$t.Id].Sw.IsChecked = $true } }
    Update-Pending
} })
(El 'BtnAllOff').Add_Click({ Invoke-Safe {
    foreach ($t in $Tweaks) { $script:Cards[$t.Id].Sw.IsChecked = $false }
    Update-Pending
} })
(El 'BtnUndoAll').Add_Click({ Invoke-Safe { Invoke-UndoAll } })
(El 'BtnRstrui').Add_Click({ Start-Process rstrui.exe })
(El 'BtnFolder').Add_Click({ Open-Link $DataDir })
(El 'BtnSource').Add_Click({ Open-Link $RepoUrl })
(El 'BtnUpdate').Add_Click({ Invoke-Safe { Show-Toast 'Güncellemeler denetleniyor...' 'good'; Start-UpdateCheck -Manual } })
$chkUpd = El 'ChkUpdate'
$chkUpd.IsChecked = ($State.CheckUpdates -ne $false)
$chkUpd.Add_Click({ $State.CheckUpdates = [bool](El 'ChkUpdate').IsChecked; Save-State; Log "Başlangıç güncelleme denetimi: $(if ($State.CheckUpdates) { 'açık' } else { 'kapalı' })." })
(El 'BtnReport').Add_Click({
    Invoke-Safe {
        $r = Get-SupportReport
        if (Show-Confirm 'Destek raporu panoya kopyalansın mı?' "Aşağıdaki metin sadece panoya kopyalanır, hiçbir yere gönderilmez. İstediğin yere yapıştırabilirsin.`n`n$r" 'Kopyala') {
            [Windows.Clipboard]::SetText($r)
            Show-Toast 'Destek raporu panoya kopyalandı.' 'good'
        }
    }
})

(El 'BtnMin').Add_Click({ $script:Win.WindowState = 'Minimized' })
(El 'BtnClose').Add_Click({ $script:Win.Close() })
(El 'Header').Add_MouseLeftButtonDown({ try { $script:Win.DragMove() } catch { } })
(El 'Logo').Add_MouseLeftButtonDown({ try { $script:Win.DragMove() } catch { } })

$script:Win.Add_PreviewKeyDown({
    if ((El 'Modal').Visibility -eq 'Visible') {
        if ($_.Key -eq 'Escape') { Close-Modal $false; $_.Handled = $true }
        elseif ($_.Key -eq 'Return') { Close-Modal $true; $_.Handled = $true }
    } elseif ($script:Working) { $_.Handled = $true }
})
$script:Win.Dispatcher.Add_UnhandledException({
    Log "Beklenmeyen hata: $($_.Exception.Message)"
    Show-Toast "Beklenmeyen bir hata oluştu: $($_.Exception.Message)" 'bad'
    $script:Working = $false
    (El 'Busy').Visibility = 'Collapsed'
    $_.Handled = $true
})

Show-Page 'home'
$script:Win.Add_ContentRendered({
    Invoke-Safe {
        Log "ClearFrame $AppVersion başlatıldı ($OsName)."
        if ($script:StateWarning) { Log $script:StateWarning }
        # Tarama açılış ekranında yapıldıysa sonucu hemen göster; yapılamadıysa şimdi arka planda tara
        if ($script:Sys) { Show-ScanResult } else { Start-AsyncScan }
        Refresh-Backup
        # Başlangıçta güncelleme denetimi (kapatılabilir): yalnızca sürüm numarasını okur
        if ($State.CheckUpdates -ne $false) { Start-UpdateCheck }
    }
})

# Açılış ekranı: sistem taraması burada biter, ana pencere dolu açılır (boş bekleme ekranı olmaz).
# Tarama 20 sn'de bitmezse açılış ekranı yine kapanır, ana pencere taramayı kendisi sürdürür.
try {
    $script:Splash = [Windows.Markup.XamlReader]::Parse(@'
<Window __NS__ Width="340" Height="230" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        WindowStartupLocation="CenterScreen" ResizeMode="NoResize" ShowInTaskbar="True" Title="ClearFrame" Topmost="True">
  <Border CornerRadius="16" Background="#15161D" BorderBrush="#2A2B38" BorderThickness="1">
    <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
      <Border Width="64" Height="64" CornerRadius="18" HorizontalAlignment="Center">
        <Border.Background>
          <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
            <GradientStop Color="#8B6CFF" Offset="0"/>
            <GradientStop Color="#6A4CE0" Offset="1"/>
          </LinearGradientBrush>
        </Border.Background>
        <Viewbox Width="36" Height="36">
          <Canvas Width="24" Height="24">
            <Path Stroke="White" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"
                  Data="M4,8 L4,4 L8,4 M16,4 L20,4 L20,8 M4,16 L4,20 L8,20 M16,20 L20,20 L20,16"/>
            <Path Stroke="White" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"
                  Data="M7,15 L11,11 L14,13 L18,8"/>
          </Canvas>
        </Viewbox>
      </Border>
      <TextBlock Text="ClearFrame" Foreground="White" FontSize="20" FontWeight="SemiBold" Margin="0,14,0,2" HorizontalAlignment="Center" FontFamily="Segoe UI"/>
      <TextBlock Text="Sistem taranıyor..." Foreground="#9A9BB0" FontSize="12.5" HorizontalAlignment="Center" FontFamily="Segoe UI"/>
      <ProgressBar IsIndeterminate="True" Width="180" Height="3" Margin="0,16,0,0" Foreground="#8B6CFF" Background="#262734" BorderThickness="0"/>
    </StackPanel>
  </Border>
</Window>
'@.Replace('__NS__', $NS))
    $script:Splash.Icon = $script:Win.Icon
    $script:SplashTimer = New-Object Windows.Threading.DispatcherTimer
    $script:SplashTimer.Interval = [TimeSpan]::FromSeconds(20)
    $script:SplashTimer.Add_Tick({ $script:SplashTimer.Stop(); $script:Splash.Close() })
    $script:Splash.Add_ContentRendered({
        $script:SplashTimer.Start()
        Start-ScanJob { $script:SplashTimer.Stop(); $script:Splash.Close() }
    })
    [void]$script:Splash.ShowDialog()
} catch { Log "Açılış ekranı: $($_.Exception.Message)" }

[void]$script:Win.ShowDialog()
