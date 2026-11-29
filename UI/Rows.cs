// Filas de las tablas de la interfaz (se compila en memoria al abrir la ventana; no se guarda ninguna DLL).
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Data;

namespace CyberKit
{
    // Traducción: textos exactos y plantillas con {0}, {1}… («{0} visibles{1}»). Los trozos que rellenan los huecos se
    // traducen a su vez; si no hay plantilla se prueba línea a línea y por partes separadas con « · ». Lo que no está
    // en Lang\*.tsv (nombres, rutas, fichas del catálogo) se muestra tal cual.
    public static class I18n
    {
        class Tpl { public string Anchor; public Regex Rx; public int[] Order; public string Out; public int Len; public bool Label; }
        static readonly Dictionary<string, Dictionary<string, string>> Tables = new Dictionary<string, Dictionary<string, string>>();
        static readonly Dictionary<string, List<Tpl>> Tpls = new Dictionary<string, List<Tpl>>();
        static readonly Dictionary<string, string> Cache = new Dictionary<string, string>(StringComparer.Ordinal);
        static readonly Regex Hole = new Regex(@"\{(\d+)\}");
        static string lang = "es";
        public static string Lang { get { return lang; } set { lang = value; Cache.Clear(); } }
        public static void Clear() { Tables.Clear(); Tpls.Clear(); Cache.Clear(); }
        public static void Add(string l, string es, string text)
        {
            if (!Tables.ContainsKey(l)) Tables[l] = new Dictionary<string, string>(StringComparer.Ordinal);
            Tables[l][es] = text; Tpls.Remove(l);
        }
        static List<Tpl> Templates(string l)
        {
            List<Tpl> r;
            if (Tpls.TryGetValue(l, out r)) return r;
            r = new List<Tpl>();
            foreach (KeyValuePair<string, string> kv in Tables[l])
            {
                MatchCollection ms = Hole.Matches(kv.Key);
                if (ms.Count == 0) continue;
                StringBuilder sb = new StringBuilder("^"); int pos = 0; string anchor = ""; List<int> ord = new List<int>();
                foreach (Match m in ms)
                {
                    string lit = kv.Key.Substring(pos, m.Index - pos);
                    if (lit.Length > anchor.Length) anchor = lit;
                    sb.Append(Regex.Escape(lit)).Append("(.*?)"); ord.Add(int.Parse(m.Groups[1].Value)); pos = m.Index + m.Length;
                }
                string end = kv.Key.Substring(pos); if (end.Length > anchor.Length) anchor = end;
                sb.Append(Regex.Escape(end)).Append("$");
                if (Regex.Matches(anchor, @"\p{L}").Count < 3) continue;
                r.Add(new Tpl { Anchor = anchor, Rx = new Regex(sb.ToString(), RegexOptions.Singleline | RegexOptions.CultureInvariant), Order = ord.ToArray(), Out = kv.Value, Label = kv.Key.Contains(": {"), Len = Hole.Replace(kv.Key, "").Length });
            }
            r.Sort(delegate(Tpl a, Tpl b) { return b.Len.CompareTo(a.Len); });
            Tpls[l] = r; return r;
        }
        public static string T(string s)
        {
            if (lang == "es" || string.IsNullOrEmpty(s)) return s;
            string v;
            if (Cache.TryGetValue(s, out v)) return v;
            v = One(lang, s, 0);
            if (v == null && lang == "ca-valencia") v = One("ca", s, 0);
            if (v == null) v = s;
            if (Cache.Count > 4000) Cache.Clear();
            Cache[s] = v; return v;
        }
        public static bool Has(string l, string s) { return Tables.ContainsKey(l) && One(l, s, 0) != null; }
        static string Part(string l, string s, int depth)
        {
            string v = One(l, s, depth + 1);
            if (v == null && l == "ca-valencia") v = One("ca", s, depth + 1);
            return v ?? s;
        }
        static string One(string l, string s, int depth)
        {
            Dictionary<string, string> t;
            if (depth > 5 || !Tables.TryGetValue(l, out t)) return null;
            string core = s.Trim(), v;
            if (core.Length == 0) return null;
            string pre = s.Substring(0, s.IndexOf(core, StringComparison.Ordinal)), post = s.Substring(pre.Length + core.Length);
            string key = core.Replace("\r\n", "\n");
            if (t.TryGetValue(key, out v)) return pre + v + post;
            foreach (Tpl p in Templates(l))
            {
                if (key.IndexOf(p.Anchor, StringComparison.Ordinal) < 0) continue;
                if (p.Len < 25 && !p.Label && (key.Length > p.Len + 60 || key.IndexOf(". ", StringComparison.Ordinal) >= 0)) continue;   // plantilla corta sin rótulo «X: …»: no debe tocar frases largas
                Match m = p.Rx.Match(key);
                if (!m.Success) continue;
                string o = p.Out;
                for (int i = 0; i < p.Order.Length; i++) o = o.Replace("{" + p.Order[i] + "}", "\u0001" + p.Order[i] + "\u0002");
                for (int i = 0; i < p.Order.Length; i++) o = o.Replace("\u0001" + p.Order[i] + "\u0002", Part(l, m.Groups[i + 1].Value, depth));
                return pre + o + post;
            }
            string[] seps = new string[] { "\n", " · ", "  " };
            foreach (string sep in seps)
            {
                if (key.IndexOf(sep, StringComparison.Ordinal) < 0) continue;
                string[] a = key.Split(new string[] { sep }, StringSplitOptions.None);
                bool any = false;
                for (int i = 0; i < a.Length; i++) { string x = One(l, a[i], depth + 1); if (x != null) { a[i] = x; any = true; } else if (l == "ca-valencia" && (x = One("ca", a[i], depth + 1)) != null) { a[i] = x; any = true; } }
                if (any) return pre + string.Join(sep, a) + post;
            }
            return null;
        }
    }

    public class TrConverter : IValueConverter
    {
        public object Convert(object value, Type type, object parameter, CultureInfo culture) { string s = value as string; return s == null ? value : I18n.T(s); }
        public object ConvertBack(object value, Type type, object parameter, CultureInfo culture) { return value; }
    }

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
