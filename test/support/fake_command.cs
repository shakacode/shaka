// A test stand-in for a Windows command such as gh.exe. Shaka accepts only NAME.exe on Windows,
// so FakeCommand copies this launcher beside the extensionless Ruby fake NAME. It starts the Ruby
// that the fake's shebang names, passes the fake and every argument through, and returns its exit status.
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;

class FakeCommand
{
    static int Main(string[] args)
    {
        string launcher = Assembly.GetEntryAssembly().Location;
        string script = Path.Combine(Path.GetDirectoryName(launcher), Path.GetFileNameWithoutExtension(launcher));
        string shebang;
        using (StreamReader reader = new StreamReader(script)) shebang = reader.ReadLine() ?? "";
        // Only an interpreter named by full path runs, so a fixture that rewrites its shebang
        // to a bare name such as node cannot start whatever that name finds on PATH.
        string interpreter = shebang.StartsWith("#!") ? shebang.Substring(2).Trim() : "";
        if (!FullPath(interpreter) || !File.Exists(interpreter))
        {
            Console.Error.WriteLine("fake command " + script + " does not name an interpreter by full path");
            return 127;
        }

        StringBuilder line = new StringBuilder(Quote(script));
        foreach (string arg in args) line.Append(' ').Append(Quote(arg));
        ProcessStartInfo start = new ProcessStartInfo(interpreter, line.ToString());
        start.UseShellExecute = false;
        using (Process child = Process.Start(start))
        {
            child.WaitForExit();
            return child.ExitCode;
        }
    }

    // A drive letter followed by a separator, such as C:\ or C:/. Path.IsPathRooted also accepts
    // \ruby.exe and C:ruby.exe, which resolve against the current drive or directory.
    static bool FullPath(string path)
    {
        return path.Length > 3 && char.IsLetter(path[0]) && path[1] == ':' && (path[2] == '\\' || path[2] == '/');
    }

    // Quotes ARG so the child's command-line parser reads it back unchanged: backslashes are
    // literal unless they precede a quote, and a quote is escaped with one backslash. Every
    // argument is quoted, because Ruby on Windows expands an unquoted ? or * as a file glob.
    static string Quote(string arg)
    {
        StringBuilder quoted = new StringBuilder("\"");
        int backslashes = 0;
        foreach (char c in arg)
        {
            if (c == '\\')
            {
                backslashes++;
                continue;
            }
            quoted.Append('\\', c == '"' ? backslashes * 2 + 1 : backslashes);
            quoted.Append(c);
            backslashes = 0;
        }
        quoted.Append('\\', backslashes * 2);
        quoted.Append('"');
        return quoted.ToString();
    }
}
