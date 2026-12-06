# 產生 App 的圖示：金色圓角方塊上，用深藍色線條畫的戴墨鏡的阿舍（跟阿舍雲管理的圖示同一張線稿、兩個顏色對調）。
#
# 用法（Windows PowerShell 5.1 或 PowerShell 7），在 arthur-drive-app 裡：
#   powershell -NoProfile -ExecutionPolicy Bypass -File tool\make_icons.ps1
# 會覆寫：windows\runner\resources\app_icon.ico、android 的 mipmap-*\ic_launcher.png、
# macos 的 AppIcon.appiconset\app_icon_*.png、assets\icon.png（登入畫面）、assets\tray.png（系統匣）。
#
# 64 像素以下照固定的表各自調整線條；更大的尺寸照比例算。Mac 的圖示四周多留一圈（照 macOS 圖示的格線，
# 方塊約占 80%）。

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$sizes = @(16, 20, 24, 32, 40, 48, 64, 128, 256)

$gold = [System.Drawing.Color]::FromArgb(181, 160, 0)
$navyBottom = [System.Drawing.Color]::FromArgb(20, 29, 50)

# 線稿：每一筆是 x,y 交錯的座標。
$strokes = [ordered]@{
    hair = @(462,678, 466,650, 465,615, 458,588, 452,570, 445,548, 440,520, 440,470, 443,440, 447,418, 455,395, 460,370, 462,345, 470,318, 478,295, 490,270, 500,250, 515,222, 535,200, 555,180, 570,160, 590,140, 605,130, 630,118, 660,102, 690,88, 720,76, 755,62, 790,48, 820,37, 850,25, 870,18, 910,13, 940,10, 980,8, 1000,5, 1040,6, 1080,10, 1110,16, 1130,18, 1170,18, 1210,24, 1250,33, 1280,45, 1300,55, 1330,68, 1360,80, 1380,100, 1405,125, 1425,150, 1440,175, 1450,200, 1465,225, 1480,255, 1493,285, 1497,315, 1498,360, 1502,400, 1504,440, 1504,470, 1507,500, 1508,527)
    fringe = @(497,712, 497,680, 497,640, 496,600, 497,575, 510,563, 525,548, 540,535, 555,513, 565,497, 578,480, 590,455, 600,432, 605,410, 612,390, 620,370, 630,345, 638,325, 655,307, 680,288, 705,272, 735,255, 765,240, 795,230, 815,222, 830,215, 875,215, 920,215, 935,212, 975,212, 990,222, 1005,235, 1020,250, 1030,265, 1038,280, 1042,300, 1043,330, 1048,350, 1055,370, 1065,385, 1075,400, 1085,418, 1100,438, 1115,455, 1135,465, 1155,475, 1175,488, 1195,497, 1210,512, 1218,530, 1225,550, 1235,570)
    glasses = @(335,778, 348,770, 365,763, 385,755, 405,747, 425,737, 445,728, 470,720, 500,712, 530,708, 560,705, 600,705, 630,708, 655,714, 675,720, 690,720, 705,715, 722,706, 735,696, 750,680, 765,668, 785,655, 805,643, 825,632, 850,625, 880,620, 900,612, 920,604, 945,597, 975,592, 1000,590, 1030,588, 1060,586, 1100,586, 1135,587, 1160,582, 1190,577, 1220,574, 1250,570, 1280,566, 1300,562, 1330,561, 1335,568, 1343,578, 1320,584, 1290,590, 1260,596, 1240,600, 1210,607, 1180,614, 1150,621, 1125,628, 1112,637, 1105,650, 1103,680, 1100,700, 1098,735, 1095,770, 1085,795, 1070,815, 1052,838, 1030,852, 1000,860, 970,866, 940,873, 910,883, 870,884, 835,883, 812,870, 790,855, 775,838, 765,818, 752,795, 740,775, 732,762, 715,755, 700,757, 692,765, 690,785, 685,805, 684,835, 683,860, 672,882, 660,902, 652,925, 645,935, 625,940, 600,950, 575,955, 550,958, 535,962, 480,963, 455,958, 432,947, 412,928, 397,905, 385,878, 375,855, 367,838, 360,828, 345,820, 338,815, 334,800, 335,778)
    sideburn = @(1243,603, 1250,612, 1265,625, 1272,645, 1273,680, 1273,720, 1273,760, 1280,780, 1290,800, 1300,822, 1308,832)
    ear = @(1315,835, 1316,810, 1320,780, 1325,760, 1330,740, 1338,715, 1345,690, 1355,665, 1365,645, 1375,625, 1385,610, 1398,597, 1410,580, 1425,565, 1440,547, 1455,540, 1470,528, 1500,528, 1520,535, 1530,545, 1545,560, 1555,580, 1562,600, 1562,625, 1562,655, 1555,675, 1545,692, 1540,705, 1537,725, 1535,745, 1528,768, 1520,790, 1510,815, 1500,835, 1490,855, 1480,872, 1470,890, 1455,908, 1440,922, 1425,932, 1408,942, 1385,942, 1362,942, 1350,935, 1340,928)
    jaw = @(540,962, 548,978, 555,995, 563,1015, 572,1038, 580,1058, 590,1080, 598,1100, 605,1120, 615,1140, 625,1157, 632,1175, 640,1193, 648,1212, 657,1232, 665,1250, 672,1268, 680,1290, 690,1315, 700,1340, 710,1365, 720,1388, 730,1405, 742,1418, 760,1425, 780,1432, 795,1438, 825,1442, 860,1443, 895,1437, 920,1428, 945,1413, 965,1400, 990,1385, 1010,1370, 1035,1355, 1060,1335, 1085,1312, 1110,1293, 1135,1275, 1160,1257, 1180,1240, 1200,1218, 1218,1195, 1235,1170, 1250,1148, 1262,1125, 1272,1105, 1280,1080, 1285,1063, 1293,1045, 1300,1025, 1308,1003, 1315,980, 1320,960, 1330,940, 1338,928)
    neck = @(1360,945, 1357,965, 1350,990, 1347,1015, 1343,1045, 1340,1075, 1337,1100, 1335,1130, 1335,1160, 1335,1180, 1340,1200, 1345,1220, 1352,1240, 1360,1258, 1372,1280, 1385,1305, 1398,1328, 1410,1350, 1422,1370, 1438,1383, 1428,1395, 1410,1408, 1385,1422, 1355,1435, 1320,1450, 1285,1465, 1250,1478, 1215,1495, 1180,1510, 1155,1522, 1125,1532, 1100,1543, 1075,1553, 1045,1560, 1010,1570, 985,1580, 955,1588, 925,1597, 895,1605, 870,1613, 850,1622, 842,1633, 835,1645)
    collar = @(785,1437, 795,1460, 800,1480, 807,1505, 815,1525, 822,1545, 826,1570, 828,1595, 832,1620, 835,1645)
    leftShoulder = @(670,1270, 650,1280, 630,1292, 605,1302, 580,1310, 555,1322, 530,1332, 510,1342, 490,1357, 470,1372, 450,1388, 430,1402, 405,1420, 385,1432, 372,1448, 355,1462, 340,1475, 328,1490, 315,1505, 300,1516, 282,1525, 265,1540, 250,1555, 240,1575, 225,1600, 210,1618, 198,1638, 185,1660, 170,1680, 155,1700, 140,1720, 125,1740, 110,1760, 98,1780, 88,1800, 78,1830, 70,1850, 60,1875, 50,1900, 42,1918)
    rightShoulder = @(1350,1215, 1370,1218, 1395,1228, 1420,1240, 1445,1252, 1468,1265, 1490,1282, 1505,1300, 1520,1325, 1530,1350, 1543,1373, 1552,1395, 1560,1415, 1580,1415, 1600,1428, 1608,1440, 1615,1460, 1622,1478, 1640,1490, 1665,1500, 1700,1508, 1735,1518, 1770,1530, 1810,1540, 1850,1553, 1885,1565, 1910,1578, 1932,1590)
}

# 三種畫法：取線稿的哪一塊（正方形，原圖座標）、畫哪幾筆。
$bust = @{ X = 50; Y = -100; Side = 1800; Names = @($strokes.Keys) }
$bustSimple = @{ X = 120; Y = -60; Side = 1700; Names = @('hair', 'fringe', 'glasses', 'ear', 'jaw', 'neck', 'collar', 'leftShoulder', 'rightShoulder') }
$head = @{ X = 270; Y = -30; Side = 1490; Names = @('hair', 'glasses', 'ear', 'jaw') }

# 每個尺寸：方塊四周留白（像素）、線條粗細（像素）、畫法。
$specs = @{
    16 = @{ Margin = 1; Width = 1.5; Art = $head }
    20 = @{ Margin = 1; Width = 1.6; Art = $head }
    24 = @{ Margin = 1; Width = 1.8; Art = $head }
    32 = @{ Margin = 1; Width = 2.0; Art = $head }
    40 = @{ Margin = 2; Width = 2.1; Art = $bustSimple }
    48 = @{ Margin = 2; Width = 2.3; Art = $bustSimple }
    64 = @{ Margin = 2; Width = 2.7; Art = $bust }
    128 = @{ Margin = 4; Width = 4.2; Art = $bust }
    180 = @{ Margin = 0; Width = 5.4; Art = $bust; FullBleed = $true }
    192 = @{ Margin = 6; Width = 5.6; Art = $bust }
    256 = @{ Margin = 8; Width = 6.8; Art = $bust }
}

function Get-Points($values) {
    $points = New-Object 'System.Drawing.PointF[]' ($values.Count / 2)
    for ($i = 0; $i -lt $points.Length; $i++) {
        $points[$i] = New-Object System.Drawing.PointF($values[2 * $i], $values[2 * $i + 1])
    }
    return , $points
}

function New-RoundedRectangle([float]$x, [float]$y, [float]$width, [float]$height, [float]$radius) {
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $diameter = 2 * $radius
    $path.AddArc($x, $y, $diameter, $diameter, 180, 90)
    $path.AddArc($x + $width - $diameter, $y, $diameter, $diameter, 270, 90)
    $path.AddArc($x + $width - $diameter, $y + $height - $diameter, $diameter, $diameter, 0, 90)
    $path.AddArc($x, $y + $height - $diameter, $diameter, $diameter, 90, 90)
    $path.CloseFigure()
    return $path
}

function Get-Spec([int]$size, [bool]$mac) {
    if ($mac) {
        $margin = [Math]::Round($size * 0.1)
        return @{ Margin = $margin; Width = [Math]::Max(1.5, $size * 0.8 * 0.0265); Art = $(if ($size -le 32) { $head } elseif ($size -le 64) { $bustSimple } else { $bust }) }
    }
    if ($specs.ContainsKey($size)) { return $specs[$size] }
    return @{ Margin = [Math]::Round($size * 0.031); Width = $size * 0.0265; Art = $bust }
}

function New-IconBitmap([int]$size, [bool]$mac = $false) {
    $spec = Get-Spec $size $mac
    $art = $spec.Art
    $bitmap = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $graphics.Clear([System.Drawing.Color]::Transparent)

        # 方塊的邊落在整數像素上，小尺寸才不會糊。
        $margin = $spec.Margin
        $inner = $size - 2 * $margin
        if ($spec.FullBleed) {
            $square = New-Object System.Drawing.Drawing2D.GraphicsPath
            $square.AddRectangle((New-Object System.Drawing.RectangleF(0, 0, $size, $size)))
        }
        else {
            $square = New-RoundedRectangle $margin $margin $inner $inner ([Math]::Max(2.0, $inner * 0.2))
        }
        # 跟阿舍雲管理同一張圖、兩個顏色對調：金色的方塊、深藍的筆畫。
        $background = New-Object System.Drawing.SolidBrush($gold)
        $graphics.FillPath($background, $square)
        # 肩膀超出方塊的部分剪掉。
        $graphics.SetClip($square)

        $scale = $inner / $art.Side
        $graphics.TranslateTransform($margin, $margin)
        $graphics.ScaleTransform($scale, $scale)
        $graphics.TranslateTransform(-$art.X, -$art.Y)
        $pen = New-Object System.Drawing.Pen($navyBottom, ($spec.Width / $scale))
        $pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
        $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
        $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
        foreach ($name in $art.Names) {
            $graphics.DrawCurve($pen, (Get-Points $strokes[$name]), 0.4)
        }

        $pen.Dispose()
        $background.Dispose()
        $square.Dispose()
    }
    finally {
        $graphics.Dispose()
    }
    return $bitmap
}

# Android 8 以上的 adaptive icon 前景：透明底、只有深藍的線稿（背景另外是整片金色）。
# 畫布 108dp，啟動器只露出中間約 72dp、一定看得到的是中間 66dp：線稿置中、占畫布的 62%，
# 頭臉落在安全區裡，肩膀延伸到遮罩外面被切掉（跟舊式圖示一樣看得到整個半身）。
function New-ForegroundBitmap([int]$size) {
    $art = $bust
    $bitmap = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $graphics.Clear([System.Drawing.Color]::Transparent)
        $side = $size * 0.62
        $scale = $side / $art.Side
        $graphics.TranslateTransform((($size - $side) / 2), (($size - $side) / 2))
        $graphics.ScaleTransform($scale, $scale)
        $graphics.TranslateTransform(-$art.X, -$art.Y)
        $pen = New-Object System.Drawing.Pen($navyBottom, (($side * 0.0265) / $scale))
        $pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
        $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
        $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
        foreach ($name in $art.Names) {
            $graphics.DrawCurve($pen, (Get-Points $strokes[$name]), 0.4)
        }
        $pen.Dispose()
    }
    finally {
        $graphics.Dispose()
    }
    return $bitmap
}

# 圖示裡的點陣圖：BITMAPINFOHEADER、由下往上的 BGRA 像素、全部是 0 的 AND 遮罩（透明度看 alpha）。
function Get-DibBytes([System.Drawing.Bitmap]$bitmap) {
    $size = $bitmap.Width
    $rectangle = New-Object System.Drawing.Rectangle(0, 0, $size, $size)
    $data = $bitmap.LockBits($rectangle, [System.Drawing.Imaging.ImageLockMode]::ReadOnly,
        [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
        $stride = $data.Stride
        $pixels = New-Object byte[] ($stride * $size)
        [System.Runtime.InteropServices.Marshal]::Copy($data.Scan0, $pixels, 0, $pixels.Length)
    }
    finally {
        $bitmap.UnlockBits($data)
    }
    $maskStride = [int]([Math]::Ceiling($size / 32.0) * 4)
    $stream = New-Object System.IO.MemoryStream
    $writer = New-Object System.IO.BinaryWriter($stream)
    $writer.Write([int]40)
    $writer.Write([int]$size)
    $writer.Write([int]($size * 2))
    $writer.Write([int16]1)
    $writer.Write([int16]32)
    $writer.Write([int]0)
    $writer.Write([int]($size * $size * 4 + $maskStride * $size))
    $writer.Write([int]0)
    $writer.Write([int]0)
    $writer.Write([int]0)
    $writer.Write([int]0)
    for ($y = $size - 1; $y -ge 0; $y--) {
        $writer.Write($pixels, $y * $stride, $size * 4)
    }
    $writer.Write((New-Object byte[] ($maskStride * $size)))
    $writer.Flush()
    return , $stream.ToArray()
}

function Get-PngBytes([System.Drawing.Bitmap]$bitmap) {
    $stream = New-Object System.IO.MemoryStream
    $bitmap.Save($stream, [System.Drawing.Imaging.ImageFormat]::Png)
    return , $stream.ToArray()
}

function Save-Preview([string]$path) {
    $backgrounds = @([System.Drawing.Color]::FromArgb(32, 32, 32), [System.Drawing.Color]::FromArgb(243, 243, 243))
    $rowHeight = 290
    $width = 20
    foreach ($size in $sizes) { $width += $(if ($size -le 48) { 4 * $size } else { $size }) + 14 }
    $sheet = New-Object System.Drawing.Bitmap($width, ($rowHeight * $backgrounds.Count))
    $graphics = [System.Drawing.Graphics]::FromImage($sheet)
    try {
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
        $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::Half
        for ($row = 0; $row -lt $backgrounds.Count; $row++) {
            $top = $row * $rowHeight
            $brush = New-Object System.Drawing.SolidBrush($backgrounds[$row])
            $graphics.FillRectangle($brush, 0, $top, $width, $rowHeight)
            $brush.Dispose()
            $x = 10
            foreach ($size in $sizes) {
                $bitmap = New-IconBitmap $size
                $graphics.DrawImage($bitmap, $x, $top + 10, $size, $size)
                $zoom = if ($size -le 48) { 4 } else { 1 }
                if ($zoom -gt 1) { $graphics.DrawImage($bitmap, $x, $top + 20 + $size, $size * $zoom, $size * $zoom) }
                $x += $size * $zoom + 14
                $bitmap.Dispose()
            }
        }
    }
    finally {
        $graphics.Dispose()
    }
    $sheet.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $sheet.Dispose()
}

function Write-Icon([string]$path, [int[]]$iconSizes) {
    $images = New-Object 'System.Collections.Generic.List[byte[]]'
    foreach ($size in $iconSizes) {
        $bitmap = New-IconBitmap $size
        try {
            if ($size -ge 128) { $images.Add((Get-PngBytes $bitmap)) } else { $images.Add((Get-DibBytes $bitmap)) }
        }
        finally {
            $bitmap.Dispose()
        }
    }

    $file = [System.IO.File]::Create($path)
    $writer = New-Object System.IO.BinaryWriter($file)
    try {
        $writer.Write([int16]0)
        $writer.Write([int16]1)
        $writer.Write([int16]$iconSizes.Count)
        $offset = 6 + 16 * $iconSizes.Count
        for ($i = 0; $i -lt $iconSizes.Count; $i++) {
            $dimension = if ($iconSizes[$i] -ge 256) { 0 } else { $iconSizes[$i] }
            $writer.Write([byte]$dimension)
            $writer.Write([byte]$dimension)
            $writer.Write([byte]0)
            $writer.Write([byte]0)
            $writer.Write([int16]1)
            $writer.Write([int16]32)
            $writer.Write([int]$images[$i].Length)
            $writer.Write([int]$offset)
            $offset += $images[$i].Length
        }
        foreach ($bytes in $images) { $writer.Write($bytes) }
    }
    finally {
        $writer.Close()
    }
    Write-Output "已產生 $path（$((Get-Item $path).Length) 位元組）"
}


$root = Split-Path $PSScriptRoot -Parent

function Save-Png([int]$size, [string]$relative, [bool]$mac = $false) {
    $path = Join-Path $root $relative
    New-Item -ItemType Directory -Force -Path (Split-Path $path -Parent) | Out-Null
    $bitmap = New-IconBitmap $size $mac
    try { $bitmap.Save($path, [System.Drawing.Imaging.ImageFormat]::Png) } finally { $bitmap.Dispose() }
    Write-Output "已產生 $relative"
}

Write-Icon (Join-Path $root 'windows\runner\resources\app_icon.ico') $sizes
foreach ($pair in @(@('mdpi', 48), @('hdpi', 72), @('xhdpi', 96), @('xxhdpi', 144), @('xxxhdpi', 192))) {
    Save-Png $pair[1] "android\app\src\main\res\mipmap-$($pair[0])\ic_launcher.png"
}
# adaptive icon：前景 108dp（每個密度各一張），背景是金色，monochrome（主題圖示）用同一張前景的輪廓。
foreach ($pair in @(@('mdpi', 108), @('hdpi', 162), @('xhdpi', 216), @('xxhdpi', 324), @('xxxhdpi', 432))) {
    $relative = "android\app\src\main\res\mipmap-$($pair[0])\ic_launcher_foreground.png"
    $bitmap = New-ForegroundBitmap $pair[1]
    try { $bitmap.Save((Join-Path $root $relative), [System.Drawing.Imaging.ImageFormat]::Png) } finally { $bitmap.Dispose() }
    Write-Output "已產生 $relative"
}
$utf8 = New-Object System.Text.UTF8Encoding($false)
$anydpi = Join-Path $root 'android\app\src\main\res\mipmap-anydpi-v26'
New-Item -ItemType Directory -Force -Path $anydpi | Out-Null
[System.IO.File]::WriteAllText((Join-Path $anydpi 'ic_launcher.xml'), @"
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
    <monochrome android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>

"@.Replace("`r`n", "`n"), $utf8)
$values = Join-Path $root 'android\app\src\main\res\values'
New-Item -ItemType Directory -Force -Path $values | Out-Null
$hex = '#{0:X2}{1:X2}{2:X2}' -f $gold.R, $gold.G, $gold.B
[System.IO.File]::WriteAllText((Join-Path $values 'ic_launcher_background.xml'), @"
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">$hex</color>
</resources>

"@.Replace("`r`n", "`n"), $utf8)
Write-Output '已產生 android 的 adaptive icon（mipmap-anydpi-v26\ic_launcher.xml、values\ic_launcher_background.xml）'
foreach ($size in @(16, 32, 64, 128, 256, 512, 1024)) {
    Save-Png $size "macos\Runner\Assets.xcassets\AppIcon.appiconset\app_icon_$size.png" $true
}
Save-Png 256 'assets\icon.png'
Save-Png 32 'assets\tray.png'
