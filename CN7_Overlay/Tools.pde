/* Finding ffmpeg and python on a machine that doesn't have them on PATH, and
   remembering where they are.

   "CreateProcess error=2" just means Windows couldn't find the executable — it
   is never a problem with the command itself. So: look on PATH, look in the
   usual install locations, and failing that let the user point at the .exe once
   and keep that in settings.json.                                              */

String ffmpegPath = null;
String pythonPath = null;
boolean ffmpegChecked = false;

String settingsFile() { return sketchPath("settings.json"); }

void loadSettings() {
  try {
    File f = new File(settingsFile());
    if (!f.exists()) return;
    JSONObject o = loadJSONObject(settingsFile());
    String fp = o.getString("ffmpeg", "");
    String pp = o.getString("python", "");
    if (fp.length() > 0 && new File(fp).exists()) ffmpegPath = fp;
    if (pp.length() > 0 && (new File(pp).exists() || pp.indexOf(File.separator) < 0)) pythonPath = pp;
  } catch (Exception e) { println(e); }
}

void saveSettings() {
  try {
    JSONObject o = new JSONObject();
    o.setString("ffmpeg", ffmpegPath == null ? "" : ffmpegPath);
    o.setString("python", pythonPath == null ? "" : pythonPath);
    saveJSONObject(o, settingsFile());
  } catch (Exception e) { println(e); }
}

boolean canRun(String exe, String flag) {
  if (exe == null) return false;
  try {
    ProcessBuilder pb = new ProcessBuilder(exe, flag);
    pb.redirectErrorStream(true);
    Process pr = pb.start();
    // drain so the process can exit
    java.io.InputStream is = pr.getInputStream();
    byte[] buf = new byte[4096];
    while (is.read(buf) > 0) { }
    return pr.waitFor() == 0;
  } catch (Exception e) {
    return false;
  }
}

String home() {
  String h = System.getProperty("user.home");
  return h == null ? "" : h;
}

String findFfmpeg() {
  if (ffmpegPath != null && (ffmpegPath.equals("ffmpeg") || new File(ffmpegPath).exists())) return ffmpegPath;
  if (canRun("ffmpeg", "-version")) { ffmpegPath = "ffmpeg"; saveSettings(); return ffmpegPath; }
  String la = System.getenv("LOCALAPPDATA");
  String pf = System.getenv("ProgramFiles");
  String[] guesses = {
    "C:\\ffmpeg\\bin\\ffmpeg.exe",
    (pf == null ? "C:\\Program Files" : pf) + "\\ffmpeg\\bin\\ffmpeg.exe",
    "C:\\ProgramData\\chocolatey\\bin\\ffmpeg.exe",
    (la == null ? "" : la) + "\\Microsoft\\WinGet\\Links\\ffmpeg.exe",
    home() + "\\scoop\\shims\\ffmpeg.exe",
    "/usr/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/opt/homebrew/bin/ffmpeg"
  };
  for (String gpath : guesses) {
    if (gpath != null && gpath.length() > 4 && new File(gpath).exists()) {
      ffmpegPath = gpath; saveSettings(); return ffmpegPath;
    }
  }
  return null;
}

String findPythonExe() {
  if (pythonPath != null && (pythonPath.indexOf(File.separator) < 0 || new File(pythonPath).exists())) return pythonPath;
  String[] cands = { "python3", "python", "py" };
  for (String c : cands) {
    if (canRun(c, "--version")) { pythonPath = c; saveSettings(); return pythonPath; }
  }
  String la = System.getenv("LOCALAPPDATA");
  if (la != null) {
    File progs = new File(la + "\\Programs\\Python");
    if (progs.exists()) {
      File[] vers = progs.listFiles();
      if (vers != null) for (File v : vers) {
        File exe = new File(v, "python.exe");
        if (exe.exists()) { pythonPath = exe.getAbsolutePath(); saveSettings(); return pythonPath; }
      }
    }
  }
  return null;
}

// user picks the executable by hand
void ffmpegPicked(File f) {
  if (f == null) return;
  String p = f.getAbsolutePath();
  String low = p.toLowerCase();
  if (low.endsWith(".bat") || low.endsWith(".cmd") || low.endsWith(".ps1")) {
    toast("Pick ffmpeg.exe itself, not a .bat/.cmd wrapper — wrappers mangle arguments");
    return;
  }
  ffmpegPath = p;
  saveSettings();
  ffmpegVersion = "";
  toast(canRun(ffmpegPath, "-version") ? "ffmpeg set" : "That file didn't run as ffmpeg");
}

String ffmpegVersion = "";

void ffmpegVersionThread() {
  String ff = findFfmpeg();
  if (ff == null) { ffmpegVersion = "not found"; busy = false; return; }
  busyMsg = "Asking ffmpeg its version…";
  String out = runProcessCapture(new String[]{ ff, "-version" });
  int nl = out.indexOf('\n');
  ffmpegVersion = nl > 0 ? out.substring(0, nl).trim() : out.trim();
  if (ffmpegVersion.length() > 64) ffmpegVersion = ffmpegVersion.substring(0, 64);
  busy = false;
}
void pythonPicked(File f) {
  if (f == null) return;
  pythonPath = f.getAbsolutePath();
  saveSettings();
  toast(canRun(pythonPath, "--version") ? "python set" : "That file didn't run as python");
}
