// Filas de las tablas de la interfaz (se compila en memoria al abrir la ventana; no se guarda ninguna DLL).
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace CyberKit
{
    public abstract class Notify : INotifyPropertyChanged
    {
        public event PropertyChangedEventHandler PropertyChanged;
        protected void Set<T>(ref T field, T value, string name)
        {
            if (Equals(field, value)) return;
            field = value;
            PropertyChangedEventHandler h = PropertyChanged;
            if (h != null) h(this, new PropertyChangedEventArgs(name));
        }
    }

    public class ToolRow : Notify
    {
        bool _selected; string _state = ""; string _star = ""; bool _visible = true;
        public string Id { get; set; }
        public string Name { get; set; }
        public string Category { get; set; }
        public string InstallText { get; set; }
        public string PortableText { get; set; }
        public string Warn { get; set; }
        public string Search { get; set; }
        public bool CanInstall { get; set; }
        public bool CanPortable { get; set; }
        public bool Selected { get { return _selected; } set { Set(ref _selected, value, "Selected"); } }
        public string State { get { return _state; } set { Set(ref _state, value, "State"); } }
        public string Star { get { return _star; } set { Set(ref _star, value, "Star"); } }
        public bool Visible { get { return _visible; } set { _visible = value; } }
    }

    public class KitRow
    {
        public string Id { get; set; }
        public string Name { get; set; }
        public string Version { get; set; }
        public string Date { get; set; }
        public string Signature { get; set; }
        public string Exe { get; set; }
        public string Size { get; set; }
    }

    public class UpdRow : Notify
    {
        bool _selected; string _status = "";
        public string Id { get; set; }
        public string Kind { get; set; }
        public string Name { get; set; }
        public string From { get; set; }
        public string To { get; set; }
        public string Priority { get; set; }
        public string Reason { get; set; }
        public string Size { get; set; }
        public string Notes { get; set; }
        public bool Selected { get { return _selected; } set { Set(ref _selected, value, "Selected"); } }
        public string Status { get { return _status; } set { Set(ref _status, value, "Status"); } }
    }

    public class VulnRow
    {
        public string Name { get; set; }
        public string Where { get; set; }
        public string Version { get; set; }
        public int Count { get; set; }
        public string Max { get; set; }
        public int InKev { get; set; }
        public int KevProduct { get; set; }
        public string Top { get; set; }
        public string Verdict { get; set; }
    }

    public class KbRow
    {
        public string Id { get; set; }
        public string Date { get; set; }
        public string Type { get; set; }
    }

    public static class Native
    {
        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
        public static void DarkTitleBar(IntPtr hwnd, bool dark)
        {
            int v = dark ? 1 : 0;
            try { DwmSetWindowAttribute(hwnd, 20, ref v, 4); } catch { }
        }
    }
}
