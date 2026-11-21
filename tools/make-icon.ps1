# Dibuja el icono de Inventari (1024 px, opaco: iOS aplica su propia máscara redondeada).
# Uso: powershell -ExecutionPolicy Bypass -File tools\make-icon.ps1 -Out ios\App\Assets.xcassets\AppIcon.appiconset\icon-1024.png [-Preview preview.png]
param(
    [Parameter(Mandatory = $true)][string]$Out,
    [string]$Preview
)
Add-Type -AssemblyName System.Drawing

function New-RoundedPath([single]$x, [single]$y, [single]$w, [single]$h, [single]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $r * 2
    $p.AddArc($x, $y, $d, $d, 180, 90)
    $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    $p
}

function Draw-Icon([System.Drawing.Graphics]$g, [int]$size) {
    $s = $size / 1024.0
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality

    $rect = New-Object System.Drawing.RectangleF 0, 0, $size, $size
    $bg = [System.Drawing.Drawing2D.LinearGradientBrush]::new($rect,
        [System.Drawing.Color]::FromArgb(255, 255, 149, 0),
        [System.Drawing.Color]::FromArgb(255, 226, 52, 22), [single]55)
    $g.FillRectangle($bg, $rect)

    # Esquinas del visor
    $white = [System.Drawing.Color]::White
    $pen = New-Object System.Drawing.Pen $white, (40 * $s)
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $m = 150 * $s; $l = 150 * $s; $e = $size - $m
    foreach ($c in @(@($m, $m, 1, 1), @($e, $m, -1, 1), @($m, $e, 1, -1), @($e, $e, -1, -1))) {
        $x = [single]$c[0]; $y = [single]$c[1]; $dx = [single]($c[2] * $l); $dy = [single]($c[3] * $l)
        $g.DrawLines($pen, [System.Drawing.PointF[]]@(
            (New-Object System.Drawing.PointF $x, ($y + $dy)),
            (New-Object System.Drawing.PointF $x, $y),
            (New-Object System.Drawing.PointF ($x + $dx), $y)))
    }

    # Etiqueta blanca con código de barras
    $lx = 250 * $s; $ly = 300 * $s; $lw = 524 * $s; $lh = 424 * $s
    $shadow = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(60, 120, 20, 0))
    $g.FillPath($shadow, (New-RoundedPath $lx ($ly + 14 * $s) $lw $lh (44 * $s)))
    $g.FillPath((New-Object System.Drawing.SolidBrush $white), (New-RoundedPath $lx $ly $lw $lh (44 * $s)))

    $ink = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 34, 30, 28))
    $widths = @(3, 1, 2, 1, 1, 3, 2, 1, 1, 2, 3, 1, 2, 1, 1, 2, 1, 3, 1, 2, 2, 1, 3, 1)
    $unit = 9 * $s; $gap = 6 * $s
    $total = 0; foreach ($w in $widths) { $total += $w * $unit + $gap }; $total -= $gap
    $x = $lx + ($lw - $total) / 2
    $by = $ly + 70 * $s; $bh = $lh - 140 * $s
    foreach ($w in $widths) {
        $g.FillRectangle($ink, [single]$x, [single]$by, [single]($w * $unit), [single]$bh)
        $x += $w * $unit + $gap
    }

    # Línea roja del lector con resplandor
    $cy = $ly + $lh / 2
    foreach ($glow in @(@(70, 40), @(40, 90), @(16, 255))) {
        $gp = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb($glow[1], 255, 40, 40)), ($glow[0] * $s)
        $gp.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
        $gp.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
        $g.DrawLine($gp, [single]($lx - 40 * $s), [single]$cy, [single]($lx + $lw + 40 * $s), [single]$cy)
    }
}

$bmp = New-Object System.Drawing.Bitmap 1024, 1024, ([System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
$g = [System.Drawing.Graphics]::FromImage($bmp)
Draw-Icon $g 1024
$g.Dispose()
$dir = Split-Path -Parent $Out
if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)

if ($Preview) {
    # Vista previa con la máscara redondeada de iOS, a 256 px
    $p = New-Object System.Drawing.Bitmap 256, 256, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $pg = [System.Drawing.Graphics]::FromImage($p)
    $pg.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $pg.Clear([System.Drawing.Color]::FromArgb(255, 245, 245, 245))
    $pg.SetClip((New-RoundedPath 8 8 240 240 54))
    $pg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $pg.DrawImage($bmp, 8, 8, 240, 240)
    $pg.Dispose()
    $p.Save($Preview, [System.Drawing.Imaging.ImageFormat]::Png)
    $p.Dispose()
}
$bmp.Dispose()
Write-Output "Icono: $Out"
