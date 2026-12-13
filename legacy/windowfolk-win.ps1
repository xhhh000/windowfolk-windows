param([switch]$Selftest)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$src = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Drawing;

public static class WFWin32 {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("dwmapi.dll", EntryPoint="DwmGetWindowAttribute")] public static extern int DwmRect(IntPtr h, int a, out RECT r, int n);
    [DllImport("dwmapi.dll", EntryPoint="DwmGetWindowAttribute")] public static extern int DwmInt(IntPtr h, int a, out int v, int n);

    [DllImport("user32.dll", EntryPoint="GetWindowLongPtrW")] static extern IntPtr GetLong64(IntPtr h, int i);
    [DllImport("user32.dll", EntryPoint="SetWindowLongPtrW")] static extern IntPtr SetLong64(IntPtr h, int i, IntPtr v);
    [DllImport("user32.dll", EntryPoint="GetWindowLongW")] static extern int GetLong32(IntPtr h, int i);
    [DllImport("user32.dll", EntryPoint="SetWindowLongW")] static extern int SetLong32(IntPtr h, int i, int v);

    public static void AddExStyle(IntPtr h, int flags) {
        const int GWL_EXSTYLE = -20;
        if (IntPtr.Size == 8) {
            IntPtr s = GetLong64(h, GWL_EXSTYLE);
            long f = (long)(uint)flags;
            SetLong64(h, GWL_EXSTYLE, new IntPtr(s.ToInt64() | f));
        } else {
            int s = GetLong32(h, GWL_EXSTYLE);
            SetLong32(h, GWL_EXSTYLE, s | flags);
        }
    }

    public class WinInfo {
        public long Id; public string Owner; public int X, Y, W, H, Z;
    }

    static bool Excluded(string c) {
        c = c.ToLowerInvariant();
        return c=="progman" || c=="workerw" || c=="shell_traywnd" ||
               c=="shell_tabproxywndclass" || c=="windows.ui.core.corewindow" ||
               c=="applicationframewindow";
    }

    public static List<WinInfo> Poll(int ownPid, IntPtr ownHwnd, Rectangle vs) {
        var result = new List<WinInfo>();
        int z = 0;
        EnumWindows(delegate(IntPtr h, IntPtr p) {
            if (!IsWindowVisible(h) || IsIconic(h) || h == ownHwnd) return true;
            int cloaked = 0;
            if (DwmInt(h, 14, out cloaked, 4) == 0 && cloaked != 0) return true;
            var sb = new StringBuilder(256);
            GetClassName(h, sb, 256);
            if (Excluded(sb.ToString())) return true;
            RECT r;
            int hr = DwmRect(h, 9, out r, Marshal.SizeOf(typeof(RECT)));
            if (hr != 0 || r.Right <= r.Left || r.Bottom <= r.Top) GetWindowRect(h, out r);
            int w = r.Right - r.Left, hgt = r.Bottom - r.Top;
            if (w < 80 || hgt < 40) return true;
            if (r.Right < vs.X || r.Left > vs.Right || r.Bottom < vs.Y || r.Top > vs.Bottom) return true;
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if ((int)pid == ownPid) return true;
            string owner = "unknown";
            try { owner = Process.GetProcessById((int)pid).ProcessName; } catch { }
            result.Add(new WinInfo { Id = h.ToInt64(), Owner = owner,
                     X = r.Left - vs.X, Y = r.Top - vs.Y, W = w, H = hgt, Z = z++ });
            return true;
        }, IntPtr.Zero);
        return result;
    }
}
'@
Add-Type -ReferencedAssemblies System.Drawing, System.Windows.Forms -TypeDefinition $src -ErrorAction Stop

$script:vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
$script:key = [System.Drawing.Color]::FromArgb(2, 3, 4)
$script:assetDir = Join-Path $PSScriptRoot 'windowfolk-assets'
$script:assets = @{}
if (Test-Path $script:assetDir) {
    Get-ChildItem $script:assetDir -Filter *.png | ForEach-Object {
        $script:assets[$_.Name] = [System.Drawing.Bitmap]::FromFile($_.FullName)
    }
}

$script:surfaces = @{}
$script:links = @()
$script:residents = @()
$script:paused = $false
$script:showRoads = $false
$script:lastPoll = [DateTime]::UtcNow
$script:lastTick = [DateTime]::UtcNow

function Rebuild-Surfaces($windows) {
    $new = @{}
    foreach ($w in $windows) {
        $id = [string]$w.Id
        $new[$id] = [pscustomobject]@{ Id=$id; X1=[double]$w.X+6; X2=[double]$w.X+$w.W-6; Y=[double]$w.Y; Owner=$w.Owner; Kind='ledge' }
    }
    $new['ground'] = [pscustomobject]@{ Id='ground'; X1=8.0; X2=[double]$script:vs.Width-8; Y=[double]$script:vs.Height-5; Owner='ground'; Kind='ground' }
    $script:surfaces = $new
    if ($script:residents.Count -eq 0) {
        $ledges = @($new.Values | Where-Object { $_.Kind -eq 'ledge' })
        if ($ledges.Count -gt 0) {
            $a = $ledges[0]; $b = if ($ledges.Count -gt 1) { $ledges[1] } else { $ledges[0] }
            $script:residents = @(
                (New-Object psobject -Property @{ Key='a'; Surface=$a.Id; X=(($a.X1+$a.X2)/2)-20; Direction=1; State='idle'; Frame=0; FC=0.0; SC=0.0; Travel=$null; T=0.0; Speed=46.0 }),
                (New-Object psobject -Property @{ Key='b'; Surface=$b.Id; X=(($b.X1+$b.X2)/2)+20; Direction=-1; State='idle'; Frame=0; FC=0.0; SC=0.0; Travel=$null; T=0.0; Speed=46.0 })
            )
        } else {
            $mid = $script:vs.Width / 2
            $script:residents = @(
                (New-Object psobject -Property @{ Key='a'; Surface='ground'; X=$mid-120; Direction=1; State='idle'; Frame=0; FC=0.0; SC=0.0; Travel=$null; T=0.0; Speed=46.0 }),
                (New-Object psobject -Property @{ Key='b'; Surface='ground'; X=$mid+120; Direction=-1; State='idle'; Frame=0; FC=0.0; SC=0.0; Travel=$null; T=0.0; Speed=46.0 })
            )
        }
    }
    $script:links = @($script:links | Where-Object { $new.ContainsKey($_.A) -and $new.ContainsKey($_.B) })
}

function Add-Bridge {
    $ledges = @($script:surfaces.Values | Where-Object { $_.Kind -eq 'ledge' })
    if ($ledges.Count -lt 2) { return }
    $planks = @($script:links | Where-Object { $_.Kind -eq 'plank' })
    if ($planks.Count -gt 0) { $script:links = @($script:links | Where-Object { $_.Kind -ne 'plank' }); return }
    $best = $null; $bestScore = [double]::MaxValue; $pa=$null; $pb=$null
    for ($i=0; $i -lt $ledges.Count; $i++) {
        for ($j=$i+1; $j -lt $ledges.Count; $j++) {
            $a=$ledges[$i]; $b=$ledges[$j]
            $gap = [math]::Max($a.X1,$b.X1) - [math]::Min($a.X2,$b.X2)
            $score = $gap + [math]::Abs($a.Y-$b.Y)*0.6
            if ($score -lt $bestScore) { $bestScore=$score; $pa=$a; $pb=$b }
        }
    }
    if ($pa -and $pb) {
        $ax = [math]::Min($pa.X2-8, $pb.X2-8)
        $bx = [math]::Max($pa.X1+8, $pb.X1+8)
        $len = [math]::Sqrt([math]::Pow($bx-$ax,2)+[math]::Pow($pb.Y-$pa.Y,2))
        $script:links += [pscustomobject]@{ A=$pa.Id; AX=$ax; B=$pb.Id; BX=$bx; Kind='plank'; Length=$len }
    }
}

function Add-Ladder {
    $ground = $script:surfaces['ground']
    if (-not $ground) { return }
    $ladders = @($script:links | Where-Object { $_.Kind -eq 'ladder' })
    if ($ladders.Count -gt 0) { $script:links = @($script:links | Where-Object { $_.Kind -ne 'ladder' }); return }
    $ledges = @($script:surfaces.Values | Where-Object { $_.Kind -eq 'ledge' })
    if ($ledges.Count -eq 0) { return }
    $l = $ledges[0]
    foreach ($s in $ledges) { if (($ground.Y-$s.Y) -lt ($ground.Y-$l.Y)) { $l=$s } }
    $x = [math]::Max($l.X1+12, [math]::Min(($l.X1+$l.X2)/2, $l.X2-12))
    $script:links += [pscustomobject]@{ A=$l.Id; AX=$x; B='ground'; BX=$x; Kind='ladder'; Length=[math]::Max(1.0,$ground.Y-$l.Y) }
}

function Tick-World([double]$dt) {
    if ($script:paused) { return }
    foreach ($r in $script:residents) {
        $r.FC += $dt; $r.SC += $dt
        if ($r.FC -ge 0.12) { $r.FC=0.0; $r.Frame=$r.Frame+1 }
        if ($r.SC -gt 8.0) {
            $r.SC=0.0
            $r.State = @('idle','idle','walk','walk','carrying','celebrating')[(Get-Random -Maximum 6)]
        }
        if ($r.Travel) {
            $t = $r.Travel
            $sa = $script:surfaces[$t.A]; $sb = $script:surfaces[$t.B]
            if (-not $sa -or -not $sb) { $r.Travel=$null; continue }
            $r.T += $dt*$r.Speed/[math]::Max(1.0,$t.Length)
            $f = [math]::Min(1.0,$r.T)
            $r.X = $t.AX + ($t.BX-$t.AX)*$f
            if ($f -ge 1.0) { $r.Surface=$t.B; $r.Travel=$null; $r.T=0.0; $r.State='walk' }
            continue
        }
        if ($r.State -ne 'walk') { continue }
        $s = $script:surfaces[$r.Surface]
        if (-not $s) { $r.Surface='ground'; continue }
        $nxt = $r.X + $r.Direction*$r.Speed*$dt
        $link = $null
        if ($r.Direction -gt 0 -and $nxt -gt $s.X2) {
            $link = $script:links | Where-Object { $_.Kind -eq 'plank' -and $_.A -eq $s.Id -and [math]::Abs($_.AX-$s.X2) -lt 36 } | Select-Object -First 1
        } elseif ($r.Direction -lt 0 -and $nxt -lt $s.X1) {
            $link = $script:links | Where-Object { $_.Kind -eq 'plank' -and $_.B -eq $s.Id -and [math]::Abs($_.BX-$s.X1) -lt 36 } | Select-Object -First 1
        }
        if ($link) {
            if ($link.A -eq $s.Id) {
                $r.Travel=$link; $r.X=$link.AX
            } else {
                $r.Travel=[pscustomobject]@{ A=$link.B; AX=$link.BX; B=$link.A; BX=$link.AX; Kind=$link.Kind; Length=$link.Length }
                $r.X=$link.BX
            }
            $r.T=0.0
            continue
        }
        if ($nxt -lt $s.X1 -or $nxt -gt $s.X2) { $r.Direction=$r.Direction*-1; $r.State='idle'; $nxt=$r.X }
        $r.X = $nxt
    }
}

function Draw-World($g) {
    $g.Clear($script:key)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    if ($script:showRoads) {
        $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(150,70,150,240)), 2
        foreach ($s in $script:surfaces.Values) { $g.DrawLine($pen, [int]$s.X1, [int]$s.Y, [int]$s.X2, [int]$s.Y) }
        $pen.Dispose()
    }
    foreach ($l in $script:links) {
        if (-not $script:surfaces.ContainsKey($l.A) -or -not $script:surfaces.ContainsKey($l.B)) { continue }
        $sa=$script:surfaces[$l.A]; $sb=$script:surfaces[$l.B]
        if ($l.Kind -eq 'plank') {
            $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(235,150,100,55)), 9
            $g.DrawLine($pen, [int]$l.AX, [int]$sa.Y, [int]$l.BX, [int]$sb.Y)
            $pen.Dispose()
        } else {
            $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(235,110,80,50)), 3
            $y1=[int]$sa.Y; $y2=[int]$sb.Y; $x=[int]$l.AX
            for ($i=0; $i -le 8; $i++) {
                $y = [int]($y1 + ($y2-$y1)*$i/8)
                $g.DrawLine($pen, $x-7, $y, $x+7, $y)
            }
            $g.DrawLine($pen, $x-7, $y1, $x-7, $y2)
            $g.DrawLine($pen, $x+7, $y1, $x+7, $y2)
            $pen.Dispose()
        }
    }
    foreach ($r in $script:residents) {
        $s = $script:surfaces[$r.Surface]
        if (-not $s) { continue }
        $name = 'resident_' + $r.Key + '_' + $r.State + '.png'
        if (-not $script:assets.ContainsKey($name)) { $name = 'resident_' + $r.Key + '_idle.png' }
        if (-not $script:assets.ContainsKey($name)) { continue }
        $bmp = $script:assets[$name]
        $frames = [math]::Max(1, [int]($bmp.Width/64))
        $f = $r.Frame % $frames
        $src = New-Object System.Drawing.Rectangle -ArgumentList @(($f*64),0,64,64)
        $dst = New-Object System.Drawing.Rectangle -ArgumentList @(([int]$r.X-32),([int]$s.Y-60),64,64)
        $g.DrawImage($bmp, $dst, $src, [System.Drawing.GraphicsUnit]::Pixel)
    }
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Windowfolk'
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$form.TopMost = $true
$form.ShowInTaskbar = $false
$form.BackColor = $script:key
$form.TransparencyKey = $script:key
$form.SetBounds($script:vs.X, $script:vs.Y, $script:vs.Width, $script:vs.Height)

$windows = [WFWin32]::Poll([System.Diagnostics.Process]::GetCurrentProcess().Id, [IntPtr]::Zero, $script:vs)
Rebuild-Surfaces $windows

$form.add_Paint({ param($s, $e) Draw-World $e.Graphics })

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 50
$timer.add_Tick({
    $now = [DateTime]::UtcNow
    $dt = [math]::Min(0.1, ($now - $script:lastTick).TotalSeconds)
    $script:lastTick = $now
    if (($now - $script:lastPoll).TotalSeconds -gt 0.6) {
        $script:lastPoll = $now
        $hwnd = [IntPtr]::Zero
        if ($form.IsHandleCreated) { $hwnd = [IntPtr]$form.Handle }
        Rebuild-Surfaces ([WFWin32]::Poll([System.Diagnostics.Process]::GetCurrentProcess().Id, $hwnd, $script:vs))
    }
    Tick-World $dt
    $form.Invalidate()
})

if (-not $Selftest) {
    $iconBmp = New-Object System.Drawing.Bitmap 64,64
    $ig = [System.Drawing.Graphics]::FromImage($iconBmp)
    $ig.Clear([System.Drawing.Color]::Transparent)
    $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(250,205,90))
    $ig.FillEllipse($brush, 10,20,44,32)
    $brush.Dispose(); $ig.Dispose()
    $tray = New-Object System.Windows.Forms.NotifyIcon
    $tray.Icon = [System.Drawing.Icon]::FromHandle($iconBmp.GetHicon())
    $tray.Text = 'Windowfolk for Windows'
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $i1 = $menu.Items.Add('Pause / Resume')
    $i1.add_Click({ $script:paused = -not $script:paused })
    $i2 = $menu.Items.Add('Add / remove plank')
    $i2.add_Click({ Add-Bridge })
    $i3 = $menu.Items.Add('Add / remove ladder')
    $i3.add_Click({ Add-Ladder })
    $i4 = $menu.Items.Add('Show surfaces')
    $i4.add_Click({ $script:showRoads = -not $script:showRoads })
    $i5 = $menu.Items.Add('Rescan windows')
    $i5.add_Click({ Rebuild-Surfaces ([WFWin32]::Poll([System.Diagnostics.Process]::GetCurrentProcess().Id, [IntPtr]$form.Handle, $script:vs)) })
    $i6 = $menu.Items.Add('Exit')
    $i6.add_Click({ $tray.Visible=$false; $timer.Stop(); $form.Close() })
    $tray.ContextMenuStrip = $menu
    $tray.Visible = $true
}

$form.add_Shown({
    if ($form.IsHandleCreated) {
        [WFWin32]::AddExStyle([IntPtr]$form.Handle, 0x20 -bor 0x80000 -bor 0x08000000 -bor 0x80)
    }
    $timer.Start()
    if ($Selftest) {
        [Console]::WriteLine(("selftest windows={0} surfaces={1} residents={2} assets={3}" -f $windows.Count, $script:surfaces.Count, $script:residents.Count, $script:assets.Count))
        $t = New-Object System.Windows.Forms.Timer
        $t.Interval = 700
        $t.add_Tick({ $this.Stop(); $form.Close() })
        $t.Start()
    }
})

[System.Windows.Forms.Application]::Run($form)
