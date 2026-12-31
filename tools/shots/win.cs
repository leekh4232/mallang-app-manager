using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;

// 화면 해상도와 배율을 바꾸고 창을 있는 그대로 찍는다.
public static class Win {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra; public int dmFields;
        public int dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels; public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
        public int a, b, c, d, e, f, g, h;
    }
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettingsW(string dev, int n, ref DEVMODE m);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsW(ref DEVMODE m, int flags);
    [DllImport("user32")] static extern int GetDisplayConfigBufferSizes(uint f, out uint p, out uint m);
    [DllImport("user32")] static extern int QueryDisplayConfig(uint f, ref uint p, byte[] paths, ref uint m, byte[] modes, IntPtr t);
    [DllImport("user32")] static extern int DisplayConfigGetDeviceInfo(int[] p);
    [DllImport("user32")] static extern int DisplayConfigSetDeviceInfo(int[] p);
    [DllImport("user32")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
    [DllImport("user32")] public static extern uint GetDpiForWindow(IntPtr h);
    [DllImport("user32")] public static extern uint GetDpiForSystem();
    [DllImport("user32")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32")] public static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
    [DllImport("user32")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
    [DllImport("user32")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int t, uint f);
    [DllImport("user32")] public static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32")] public static extern void mouse_event(uint f, int x, int y, int d, IntPtr e);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
    [DllImport("user32")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
    delegate bool Each(IntPtr h, IntPtr l);
    [DllImport("user32")] static extern bool EnumWindows(Each e, IntPtr l);

    public static void Aware() { SetThreadDpiAwarenessContext((IntPtr)(-4)); }

    public static string Modes() {
        var all = new SortedSet<string>(); var m = new DEVMODE(); m.dmSize = (short)Marshal.SizeOf(m);
        for (int i = 0; EnumDisplaySettingsW(null, i, ref m); i++) all.Add(m.dmPelsWidth.ToString("D4") + "x" + m.dmPelsHeight);
        return string.Join(" ", all);
    }
    public static int Resize(int w, int h) {
        var m = new DEVMODE(); m.dmSize = (short)Marshal.SizeOf(m); EnumDisplaySettingsW(null, -1, ref m);
        m.dmPelsWidth = w; m.dmPelsHeight = h; m.dmFields = 0x180000; return ChangeDisplaySettingsW(ref m, 1);
    }
    static int[] Head(int type, int size) {
        uint p, n; GetDisplayConfigBufferSizes(2, out p, out n);
        var paths = new byte[p * 72]; var modes = new byte[n * 64];
        QueryDisplayConfig(2, ref p, paths, ref n, modes, IntPtr.Zero);
        var a = new int[size / 4]; a[0] = type; a[1] = size;
        a[2] = BitConverter.ToInt32(paths, 0); a[3] = BitConverter.ToInt32(paths, 4); a[4] = BitConverter.ToInt32(paths, 8);
        return a;
    }
    // 권장 배율을 0으로 본 단계: 최소, 지금, 최대
    public static string Scale() { var a = Head(-3, 32); int r = DisplayConfigGetDeviceInfo(a); return r + ": " + a[5] + "," + a[6] + "," + a[7]; }
    public static int SetScale(int step) { var a = Head(-4, 24); a[5] = step; return DisplayConfigSetDeviceInfo(a); }

    public static string Class(IntPtr h) { var s = new StringBuilder(200); GetClassNameW(h, s, 200); return s.ToString(); }
    public static string Text(IntPtr h) { var s = new StringBuilder(200); GetWindowTextW(h, s, 200); return s.ToString(); }
    public static IntPtr[] Windows(int pid) {
        var all = new List<IntPtr>();
        EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); if (p == pid && IsWindowVisible(h)) all.Add(h); return true; }, IntPtr.Zero);
        return all.ToArray();
    }
    [DllImport("dwmapi")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out RECT r, int n);
    [DllImport("user32", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageW(IntPtr h, uint m, IntPtr w, string l);
    [DllImport("kernel32")] static extern IntPtr GlobalAlloc(uint f, IntPtr n);
    [DllImport("kernel32")] static extern IntPtr GlobalLock(IntPtr h);
    [DllImport("kernel32")] static extern bool GlobalUnlock(IntPtr h);
    static IntPtr Pair(int x, int y) { return (IntPtr)((y << 16) | (x & 0xffff)); }
    public static void Click(IntPtr h, int x, int y) { PostMessageW(h, 0x201, (IntPtr)1, Pair(x, y)); PostMessageW(h, 0x202, IntPtr.Zero, Pair(x, y)); }
    public static void Wheel(IntPtr h, int d) { PostMessageW(h, 0x20A, (IntPtr)(d << 16), IntPtr.Zero); }
    public static void Tray(IntPtr h, int x, int y) { PostMessageW(h, 0x8002, Pair(x, y), (IntPtr)0x7B); }
    // 파일을 창에 끌어다 놓은 것과 같은 알림
    public static void Drop(IntPtr h, string file) {
        var text = Encoding.Unicode.GetBytes(file + "\0\0"); var data = new byte[20 + text.Length];
        data[0] = 20; data[16] = 1; text.CopyTo(data, 20);
        var mem = GlobalAlloc(0x42, (IntPtr)data.Length); Marshal.Copy(data, 0, GlobalLock(mem), data.Length); GlobalUnlock(mem);
        PostMessageW(h, 0x233, mem, IntPtr.Zero);
    }
    // 안쪽을 정해진 크기로 맞춘다
    public static void Fit(IntPtr h, int w, int t) {
        for (int i = 0; i < 2; i++) {
            RECT o, c; GetWindowRect(h, out o); GetClientRect(h, out c);
            SetWindowPos(h, IntPtr.Zero, 60, 0, w + (o.R - o.L) - c.R, t + (o.B - o.T) - c.B, 0x14);
        }
    }
    // 제목 줄까지 있는 알림 창
    public static string ShotFrame(IntPtr h, string file) {
        RECT w, v; GetWindowRect(h, out w); DwmGetWindowAttribute(h, 9, out v, 16);
        using (var all = new Bitmap(w.R - w.L, w.B - w.T)) {
            using (var g = Graphics.FromImage(all)) { var dc = g.GetHdc(); PrintWindow(h, dc, 2); g.ReleaseHdc(dc); }
            using (var cut = all.Clone(new Rectangle(v.L - w.L, v.T - w.T, v.R - v.L, v.B - v.T), PixelFormat.Format32bppRgb)) cut.Save(file, ImageFormat.Png);
        }
        return (v.R - v.L) + "x" + (v.B - v.T);
    }
    // 테두리를 뺀 창 안쪽
    public static string Shot(IntPtr h, string file) {
        RECT w, c; GetWindowRect(h, out w); GetClientRect(h, out c); var o = new POINT(); ClientToScreen(h, ref o);
        using (var all = new Bitmap(w.R - w.L, w.B - w.T)) {
            using (var g = Graphics.FromImage(all)) { var dc = g.GetHdc(); PrintWindow(h, dc, 2); g.ReleaseHdc(dc); }
            using (var cut = all.Clone(new Rectangle(o.X - w.L, o.Y - w.T, c.R, c.B), PixelFormat.Format32bppRgb)) cut.Save(file, ImageFormat.Png);
        }
        return c.R + "x" + c.B;
    }
}
