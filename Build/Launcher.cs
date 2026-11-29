// Lanzador de Eureka_CyberKit (no necesita permisos de administrador). Un mismo código, tres ejecutables:
//  - Sin símbolos          -> Eureka_CyberKit.exe: va junto a Eureka_CyberKit.ps1 y comprueba la huella
//                             SHA-256 de cada archivo de código antes de ejecutar nada.
//  - Con SINGLEFILE        -> Eureka_CyberKit_Portable.exe: lleva todo dentro (payload.zip) y lo extrae UNA vez
//                             en %LOCALAPPDATA%\Eureka_CyberKit\app-<versión>-<huella>; en cada arranque comprueba la
//                             integridad de esa copia (y la vuelve a extraer si alguien la ha cambiado).
//                             Preferencias, registros y el kit se guardan junto al .exe (Eureka_CyberKit_Datos),
//                             así funciona desde un USB.
//  - Con SETUP             -> Eureka_CyberKit_Setup.exe: instalador por usuario (sin administrador) en
//                             %LOCALAPPDATA%\Programs\Eureka_CyberKit, con accesos directos y entrada en
//                             «Aplicaciones instaladas». Parámetros: /silencioso, /escritorio, /desinstalar.
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Windows.Forms;
#if SINGLEFILE || SETUP
using System.IO.Compression;
#endif
#if SETUP
using Microsoft.Win32;
#endif

[assembly: AssemblyTitle("Eureka_CyberKit")]
[assembly: AssemblyDescription("Herramientas de ciberseguridad por perfil, instalables con winget o portables")]
[assembly: AssemblyProduct("Eureka_CyberKit")]
[assembly: AssemblyCompany("Eureka_CyberKit")]
[assembly: AssemblyTrademark("Eureka_CyberKit")]
[assembly: System.Runtime.InteropServices.ComVisible(false)]
[assembly: AssemblyCopyright("Juan Raúl Ruiz · MIT")]
[assembly: AssemblyVersion("1.5.0.0")]
[assembly: AssemblyFileVersion("1.5.0.0")]

static class Program
{
    const string Title = "Eureka_CyberKit";
    const string Version = "1.5.0";

    [STAThread]
    static int Main(string[] args)
    {
#if SETUP
        return Setup.Run(args);
#else
        string runDir = null;
        try
        {
            string exeDir = AppDomain.CurrentDomain.BaseDirectory;
            string root = exeDir;
#if SINGLEFILE
            runDir = Payload.ExtractCached();
            root = runDir;
            Environment.SetEnvironmentVariable("CFG_DATA", Path.Combine(exeDir, "Eureka_CyberKit_Datos"));
#endif
            string script = Path.Combine(root, "Eureka_CyberKit.ps1");
            if (!File.Exists(script))
            {
                MessageBox.Show("No se encuentra Eureka_CyberKit.ps1 junto al ejecutable.\n\nCopia la carpeta completa (Modules, UI, Catalog...) o usa Eureka_CyberKit_Portable.exe.",
                    Title, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 2;
            }
#if SINGLEFILE
            // Copia en caché manipulada: se descarta y se extrae de nuevo desde el propio ejecutable
            if (Integrity.Verify(root) != null) { try { Directory.Delete(runDir, true); } catch { } runDir = Payload.ExtractCached(); root = runDir; script = Path.Combine(root, "Eureka_CyberKit.ps1"); }
#endif
            string problem = Integrity.Verify(root);
            if (problem != null)
            {
                MessageBox.Show("Por seguridad no se ha iniciado Eureka_CyberKit: los archivos de código no coinciden con los que se publicaron junto a este ejecutable.\n\n" + problem +
                    "\n\nVuelve a descargarlo o reinstálalo. Si has modificado el código a propósito, usa Eureka_CyberKit.cmd o genera de nuevo el .exe con Build\\Build-Exe.ps1.",
                    Title, MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return 3;
            }
            bool console = false;
            foreach (string a in args) if (a.TrimStart('-', '/').Equals("SinInterfaz", StringComparison.OrdinalIgnoreCase)) console = true;

            // Sin «-ExecutionPolicy Bypass» en la línea de órdenes (patrón que vigilan los antivirus): la directiva se
            // fija solo para este proceso con la variable documentada PSExecutionPolicyPreference. El código ya se ha
            // verificado arriba contra la lista de huellas; si los scripts están firmados se exige RemoteSigned.
            StringBuilder sb = new StringBuilder("-NoProfile -STA -File " + Quote(script));
            foreach (string a in args) sb.Append(' ').Append(Quote(a));
            if (!console) sb.Append(" -OcultarConsola");

            string ps = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            ProcessStartInfo psi = new ProcessStartInfo(ps, sb.ToString());
            psi.UseShellExecute = false;
            psi.EnvironmentVariables["PSExecutionPolicyPreference"] = IsSigned(script) ? "RemoteSigned" : "Bypass";
            psi.WorkingDirectory = Environment.SystemDirectory;   // nunca la carpeta de la herramienta
            psi.CreateNoWindow = !console;
            if (!console) psi.WindowStyle = ProcessWindowStyle.Hidden;
            using (Process p = Process.Start(psi))
            {
                p.WaitForExit();
                return p.ExitCode;
            }
        }
        catch (Exception ex)
        {
            MessageBox.Show("No se pudo iniciar Eureka_CyberKit:\n\n" + ex.Message, Title, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
#endif
    }

    static bool IsSigned(string file)
    {
        try { return System.Security.Cryptography.X509Certificates.X509Certificate.CreateFromSignedFile(file) != null; }
        catch { return false; }
    }

    static string Quote(string a)
    {
        if (a.Length > 0 && a.IndexOfAny(new char[] { ' ', '\t', '"' }) < 0) return a;
        return "\"" + a.Replace("\\\"", "\\\\\"").Replace("\"", "\\\"") + "\"";
    }

#if SINGLEFILE || SETUP
    static class Payload
    {
        public static void ExtractTo(string dir)
        {
            Directory.CreateDirectory(dir);
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
            {
                if (s == null) throw new InvalidOperationException("El ejecutable no contiene Eureka_CyberKit (payload.zip).");
                using (ZipArchive zip = new ZipArchive(s, ZipArchiveMode.Read))
                {
                    string full = Path.GetFullPath(dir).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
                    foreach (ZipArchiveEntry e in zip.Entries)
                    {
                        string target = Path.GetFullPath(Path.Combine(dir, e.FullName.Replace('/', Path.DirectorySeparatorChar)));
                        if (!target.StartsWith(full, StringComparison.OrdinalIgnoreCase)) continue;   // evita rutas fuera de la carpeta
                        if (e.FullName.EndsWith("/")) { Directory.CreateDirectory(target); continue; }
                        Directory.CreateDirectory(Path.GetDirectoryName(target));
                        e.ExtractToFile(target, true);
                    }
                }
            }
        }

        public static string ExtractCached()
        {
            // Carpeta del perfil del usuario (solo él y los administradores pueden escribir en ella), una por versión:
            // se extrae una vez y se reutiliza, en lugar de descomprimir en una carpeta temporal en cada arranque.
            string baseDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Eureka_CyberKit");
            Directory.CreateDirectory(baseDir);
            string tag;
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
            using (System.Security.Cryptography.SHA256 sha = System.Security.Cryptography.SHA256.Create())
                tag = BitConverter.ToString(sha.ComputeHash(s)).Replace("-", "").Substring(0, 12).ToLowerInvariant();
            string dir = Path.Combine(baseDir, "app-" + Version + "-" + tag);
            string ready = Path.Combine(dir, ".listo");
            foreach (string old in Directory.GetDirectories(baseDir))
            {
                string n = Path.GetFileName(old);
                if ((n.StartsWith("run-") || n.StartsWith("app-")) && !string.Equals(old, dir, StringComparison.OrdinalIgnoreCase)) { try { Directory.Delete(old, true); } catch { } }
            }
            if (!File.Exists(ready))
            {
                if (Directory.Exists(dir)) Directory.Delete(dir, true);
                ExtractTo(dir);
                File.WriteAllText(ready, Version);
            }
            return dir;
        }
    }
#endif

#if SETUP
    static class Setup
    {
        const string UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\Eureka_CyberKit";

        static string InstallDir { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\Eureka_CyberKit"); } }
        static string StartMenuLink { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "Eureka_CyberKit.lnk"); } }
        static string DesktopLink { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "Eureka_CyberKit.lnk"); } }

        static bool Has(string[] args, string name)
        {
            foreach (string a in args) if (a.TrimStart('-', '/').Equals(name, StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        public static int Run(string[] args)
        {
            bool silent = Has(args, "silencioso") || Has(args, "S") || Has(args, "quiet");
            try
            {
                if (Has(args, "desinstalar") || Has(args, "uninstall")) return Uninstall(silent);
                return Install(silent, Has(args, "escritorio"));
            }
            catch (Exception ex)
            {
                if (!silent) MessageBox.Show("Error:\n\n" + ex.Message, Title, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
        }

        static int Install(bool silent, bool desktop)
        {
            string dir = InstallDir;
            if (!silent)
            {
                string existing = Registry.CurrentUser.OpenSubKey(UninstallKey) != null ? "\n\nYa hay una versión instalada: se actualizará (tus preferencias y tu kit portable se conservan)." : "";
                if (MessageBox.Show("Se instalará Eureka_CyberKit " + Version + " solo para tu usuario, sin permisos de administrador, en:\n\n" + dir + existing +
                        "\n\nLas herramientas que elijas después se instalan con winget o se descargan en tu carpeta del kit.\n\n¿Continuar?",
                        Title + " · Instalación", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return 1602;
                desktop = MessageBox.Show("¿Crear también un acceso directo en el escritorio?", Title + " · Instalación", MessageBoxButtons.YesNo, MessageBoxIcon.Question) == DialogResult.Yes;
            }
            // Instalación limpia del código (los datos del usuario viven en %LOCALAPPDATA%\Eureka_CyberKit)
            if (Directory.Exists(dir))
            {
                foreach (string sub in new string[] { "Modules", "UI", "Catalog", "Lang", "Build" }) { string p = Path.Combine(dir, sub); if (Directory.Exists(p)) Directory.Delete(p, true); }
            }
            Payload.ExtractTo(dir);
            File.WriteAllText(Path.Combine(dir, "instalado.txt"), "Instalado con Eureka_CyberKit_Setup.exe " + Version + " el " + DateTime.Now.ToString("yyyy-MM-dd HH:mm") + "\r\nLos datos (preferencias, registros y kit portable) están en %LOCALAPPDATA%\\Eureka_CyberKit.\r\n", Encoding.UTF8);
            string setupCopy = Path.Combine(dir, "Desinstalar.exe");
            string self = Assembly.GetExecutingAssembly().Location;
            if (!string.IsNullOrEmpty(self) && !string.Equals(Path.GetFullPath(self), Path.GetFullPath(setupCopy), StringComparison.OrdinalIgnoreCase)) File.Copy(self, setupCopy, true);

            string exe = Path.Combine(dir, "Eureka_CyberKit.exe");
            string ico = Path.Combine(dir, @"UI\cyberkit.ico");
            CreateShortcut(StartMenuLink, exe, dir, ico, "Herramientas de ciberseguridad por perfil");
            if (desktop) CreateShortcut(DesktopLink, exe, dir, ico, "Herramientas de ciberseguridad por perfil");

            long kb = 0;
            foreach (string f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories)) kb += new FileInfo(f).Length / 1024;
            using (RegistryKey k = Registry.CurrentUser.CreateSubKey(UninstallKey))
            {
                k.SetValue("DisplayName", "Eureka_CyberKit");
                k.SetValue("DisplayVersion", Version);
                k.SetValue("Publisher", "Juan Raúl Ruiz");
                k.SetValue("InstallLocation", dir);
                k.SetValue("DisplayIcon", File.Exists(ico) ? ico : exe);
                k.SetValue("UninstallString", "\"" + setupCopy + "\" /desinstalar");
                k.SetValue("QuietUninstallString", "\"" + setupCopy + "\" /desinstalar /silencioso");
                k.SetValue("URLInfoAbout", "https://github.com/juanraul86/Eureka_CyberKit");
                k.SetValue("InstallDate", DateTime.Now.ToString("yyyyMMdd"));
                k.SetValue("EstimatedSize", (int)kb, RegistryValueKind.DWord);
                k.SetValue("NoModify", 1, RegistryValueKind.DWord);
                k.SetValue("NoRepair", 1, RegistryValueKind.DWord);
            }
            if (!silent && MessageBox.Show("Eureka_CyberKit " + Version + " se ha instalado.\n\nLo encontrarás en el menú Inicio. ¿Abrirlo ahora?", Title, MessageBoxButtons.YesNo, MessageBoxIcon.Information) == DialogResult.Yes)
            {
                ProcessStartInfo psi = new ProcessStartInfo(exe);
                psi.WorkingDirectory = dir;
                Process.Start(psi);
            }
            return 0;
        }

        static int Uninstall(bool silent)
        {
            string dir = InstallDir;
            if (!silent && MessageBox.Show("¿Desinstalar Eureka_CyberKit?\n\nNo se desinstalan las herramientas que hayas instalado con él (cada una aparece en «Aplicaciones instaladas») ni se borra tu kit portable ni tus preferencias (%LOCALAPPDATA%\\Eureka_CyberKit).",
                    Title + " · Desinstalación", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return 1602;
            foreach (string l in new string[] { StartMenuLink, DesktopLink }) { try { if (File.Exists(l)) File.Delete(l); } catch { } }
            try { Registry.CurrentUser.DeleteSubKeyTree(UninstallKey, false); } catch { }
            // El propio desinstalador está dentro de la carpeta: se borra todo menos él y un proceso de cmd
            // termina el trabajo cuando este proceso ha salido.
            string loc = Assembly.GetExecutingAssembly().Location;
            string self = string.IsNullOrEmpty(loc) ? "" : Path.GetFullPath(loc);
            if (Directory.Exists(dir))
            {
                foreach (string f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories))
                {
                    if (string.Equals(Path.GetFullPath(f), self, StringComparison.OrdinalIgnoreCase)) continue;
                    try { File.Delete(f); } catch { }
                }
            }
            if (!silent) MessageBox.Show("Eureka_CyberKit se ha desinstalado.", Title, MessageBoxButtons.OK, MessageBoxIcon.Information);
            if (Directory.Exists(dir))
            {
                // Se lanza justo antes de salir: espera unos segundos a que este proceso termine y borra la carpeta
                string cmd = Path.Combine(Environment.SystemDirectory, "cmd.exe");
                ProcessStartInfo psi = new ProcessStartInfo(cmd, "/d /c ping -n 4 127.0.0.1 >nul & rd /s /q \"" + dir + "\"");
                psi.CreateNoWindow = true; psi.UseShellExecute = false; psi.WorkingDirectory = Environment.SystemDirectory;
                Process.Start(psi);
            }
            return 0;
        }

        static void CreateShortcut(string link, string target, string workDir, string icon, string description)
        {
            Type t = Type.GetTypeFromProgID("WScript.Shell");
            object shell = Activator.CreateInstance(t);
            try
            {
                object sc = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { link });
                Type st = sc.GetType();
                st.InvokeMember("TargetPath", BindingFlags.SetProperty, null, sc, new object[] { target });
                st.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, sc, new object[] { workDir });
                st.InvokeMember("Description", BindingFlags.SetProperty, null, sc, new object[] { description });
                if (File.Exists(icon)) st.InvokeMember("IconLocation", BindingFlags.SetProperty, null, sc, new object[] { icon + ",0" });
                st.InvokeMember("Save", BindingFlags.InvokeMethod, null, sc, null);
                System.Runtime.InteropServices.Marshal.FinalReleaseComObject(sc);
            }
            finally { System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shell); }
        }
    }
#endif
}

#if !SETUP
// Verificación de integridad: compara el código con la lista de huellas incrustada al compilar
// (recurso "manifest.txt", líneas "<sha256> <ruta relativa>").
public static class Integrity
{
    static readonly string[] Patterns = { "*.ps1", "*.psm1", "*.xaml", "*.cs", "*.json", "*.tsv" };
    static readonly string[] SkipDirs = { "Build", "Dist", "Config", "Registros", "Kit", "Exportaciones", "Recetas", "Sandbox-intercambio", "Actualizaciones", ".git", ".github", "Tests", "Eureka_CyberKit_Datos" };

    public static string Verify(string root)
    {
        System.Collections.Generic.Dictionary<string, string> expected = Load();
        if (expected == null) return null;
        StringBuilder problems = new StringBuilder();
        int n = 0;
        foreach (System.Collections.Generic.KeyValuePair<string, string> kv in expected)
        {
            string file = Path.Combine(root, kv.Key.Replace('/', Path.DirectorySeparatorChar));
            if (!File.Exists(file)) { Add(problems, ref n, "Falta: " + kv.Key); continue; }
            if (!string.Equals(Hash(file), kv.Value, StringComparison.OrdinalIgnoreCase)) Add(problems, ref n, "Modificado: " + kv.Key);
        }
        string full = Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        foreach (string pattern in Patterns)
        {
            foreach (string f in Directory.GetFiles(full, pattern, SearchOption.AllDirectories))
            {
                string rel = f.Substring(full.Length).Replace(Path.DirectorySeparatorChar, '/');
                string top = rel.Contains("/") ? rel.Substring(0, rel.IndexOf('/')) : "";
                if (Array.IndexOf(SkipDirs, top) >= 0) continue;
                if (!expected.ContainsKey(rel)) Add(problems, ref n, "Añadido: " + rel);
            }
        }
        return n == 0 ? null : problems.ToString();
    }

    static void Add(StringBuilder sb, ref int n, string line)
    {
        n++;
        if (n <= 8) sb.AppendLine("• " + line);
        else if (n == 9) sb.AppendLine("• ...");
    }

    static System.Collections.Generic.Dictionary<string, string> Load()
    {
        Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("manifest.txt");
        if (s == null) return null;
        System.Collections.Generic.Dictionary<string, string> d = new System.Collections.Generic.Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        using (StreamReader r = new StreamReader(s, Encoding.UTF8))
        {
            string line;
            while ((line = r.ReadLine()) != null)
            {
                int sp = line.IndexOf(' ');
                if (sp == 64) d[line.Substring(65).Trim()] = line.Substring(0, 64);
            }
        }
        return d;
    }

    public static string Hash(string file)
    {
        using (System.Security.Cryptography.SHA256 sha = System.Security.Cryptography.SHA256.Create())
        using (FileStream fs = File.OpenRead(file))
            return BitConverter.ToString(sha.ComputeHash(fs)).Replace("-", "");
    }
}
#endif
