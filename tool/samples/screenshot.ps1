param([string]$Path)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$area = [Windows.Forms.SystemInformation]::VirtualScreen
$image = [Drawing.Bitmap]::new($area.Width, $area.Height)
$canvas = [Drawing.Graphics]::FromImage($image)
$canvas.CopyFromScreen($area.Location, [Drawing.Point]::Empty, $area.Size)
$image.Save($Path, [Drawing.Imaging.ImageFormat]::Png)
