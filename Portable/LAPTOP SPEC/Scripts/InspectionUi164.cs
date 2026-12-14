using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

// Keep the native checkbox accessibility object and value semantics. Only paint
// the indicator ourselves because the Framework grid glyph ignores cell size.
public class InspectionRetentionCell164 : DataGridViewCheckBoxCell
{
    public static int IndicatorPixels(int dpi) { return (int)Math.Round(24 * Math.Max(96, dpi) / 96.0); }
    protected override void Paint(Graphics graphics, Rectangle clipBounds, Rectangle cellBounds,
        int rowIndex, DataGridViewElementStates state, object value, object formattedValue,
        string errorText, DataGridViewCellStyle style, DataGridViewAdvancedBorderStyle border,
        DataGridViewPaintParts parts)
    {
        base.Paint(graphics, clipBounds, cellBounds, rowIndex, state, value, formattedValue,
            errorText, style, border, parts & ~DataGridViewPaintParts.ContentForeground);
        if ((parts & DataGridViewPaintParts.ContentForeground) == 0) return;
        int dpi = Math.Max((int)graphics.DpiX, DataGridView == null ? 96 : InspectionDesktop164.EffectiveDpi(DataGridView));
        int size = Math.Min(Math.Min(cellBounds.Width - 8, cellBounds.Height - 8), IndicatorPixels(dpi));
        if (size < 8) return;
        Rectangle box = new Rectangle(cellBounds.X + (cellBounds.Width - size) / 2,
            cellBounds.Y + (cellBounds.Height - size) / 2, size, size);
        bool selected = (state & DataGridViewElementStates.Selected) != 0;
        Color ink = selected ? SystemColors.HighlightText : SystemColors.ControlText;
        using (Pen pen = new Pen(ink, Math.Max(2, size / 12f)))
        {
            graphics.DrawRectangle(pen, box);
            if (value != null && value != DBNull.Value && Convert.ToBoolean(value))
            {
                graphics.DrawLines(pen, new Point[] {
                    new Point(box.Left + size / 5, box.Top + size / 2),
                    new Point(box.Left + size * 2 / 5, box.Top + size * 3 / 4),
                    new Point(box.Left + size * 4 / 5, box.Top + size / 4) });
            }
        }
    }
}

public static class InspectionDesktop164
{
    [DllImport("user32.dll", SetLastError = true)]
    static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll", SetLastError = true)]
    static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")]
    static extern uint GetDpiForWindow(IntPtr window);

    public static int EffectiveDpi(Control control)
    {
        if (control.IsHandleCreated)
        {
            try { uint dpi = GetDpiForWindow(control.Handle); if (dpi > 0) return (int)dpi; }
            catch (EntryPointNotFoundException) { }
        }
        return Math.Max(96, control.DeviceDpi);
    }

    public static string InitializeDpi()
    {
        try
        {
            if (SetProcessDpiAwarenessContext(new IntPtr(-4))) return "PerMonitorV2 process";
            if (SetThreadDpiAwarenessContext(new IntPtr(-4)) != IntPtr.Zero)
                return "PerMonitorV2 UI thread; process context already assigned";
        }
        catch (EntryPointNotFoundException) { }
        return "Host DPI context retained; inspect effective UI DPI";
    }
}
