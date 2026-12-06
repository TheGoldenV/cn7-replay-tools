/* Setup panel — everything the sketch needs from outside Processing, in one
   place, with a button for each thing instead of a toast telling you to go do
   it yourself. Opens automatically when something turns out to be missing.     */

boolean showSetupDialog = false;
String pkgStatus = "";           // result of the last check or install

boolean anyModal() { return showExportDialog || showSetupDialog; }

void openSetup() {
  findFfmpeg();
  findPythonExe();
  ffmpegChecked = true;
  showSetupDialog = true;
}

/* ask python whether the three imports are actually there */
void checkPackagesThread() {
  String py = findPythonExe();
  if (py == null) { pkgStatus = "python not set"; busy = false; return; }
  busyMsg = "Checking Python packages…";
  String code = "import importlib,sys;" +
                "miss=[m for m in ('capnp','zstandard','cantools') if importlib.util.find_spec(m) is None];" +
                "print('MISSING:'+','.join(miss) if miss else 'ALLOK')";
  String[] cmd = { py, "-c", code };
  String out = runProcessCapture(cmd);
  if (out.contains("ALLOK")) pkgStatus = "all three installed";
  else if (out.contains("MISSING:")) {
    int i = out.indexOf("MISSING:");
    pkgStatus = "missing: " + out.substring(i + 8).trim();
  } else pkgStatus = "couldn't check — see console";
  busy = false;
}

void installPackagesThread() {
  String py = findPythonExe();
  if (py == null) { pkgStatus = "python not set"; busy = false; return; }
  busyMsg = "pip install pycapnp zstandard cantools …";
  pkgStatus = "installing…";
  String[] cmd = { py, "-m", "pip", "install", "--upgrade", "pycapnp", "zstandard", "cantools" };
  int code = runProcess(cmd);
  if (code != 0) {
    busyMsg = "retrying with --user …";
    String[] cmd2 = { py, "-m", "pip", "install", "--user", "--upgrade", "pycapnp", "zstandard", "cantools" };
    code = runProcess(cmd2);
  }
  busy = false;
  if (code == 0) { pkgStatus = "installed — try the rlog again"; }
  else pkgStatus = "pip failed — see the console";
}

String runProcessCapture(String[] cmd) {
  StringBuilder sb = new StringBuilder();
  try {
    ProcessBuilder pb = new ProcessBuilder(cmd);
    pb.redirectErrorStream(true);
    Process p = pb.start();
    java.io.BufferedReader r = new java.io.BufferedReader(new java.io.InputStreamReader(p.getInputStream()));
    String line;
    while ((line = r.readLine()) != null) { println(line); sb.append(line).append("\n"); }
    p.waitFor();
  } catch (Exception e) { println(e); }
  return sb.toString();
}

void drawSetupDialog() {
  if (!showSetupDialog) return;
  inModal = true;

  noStroke(); fill(6, 8, 12, 190); rect(0, 0, width, height);
  float pw = 560, ph = 340;
  float px = (width - pw) / 2, py = (height - ph) / 2;
  fill(PANEL); rect(px, py, pw, ph, 12);
  noFill(); stroke(LINE); rect(px, py, pw, ph, 12); noStroke();

  fill(INK); textFont(fBold); textSize(20); textAlign(LEFT, TOP);
  text("Setup", px + 24, py + 20);
  fill(INK2); textFont(fReg); textSize(12);
  text("The sketch shells out to these. Point at them once and they're remembered.", px + 24, py + 48);

  // ---- ffmpeg ----
  float y = py + 84;
  boolean ffOk = findFfmpeg() != null;
  fill(INK); textFont(fBold); textSize(14); text("ffmpeg", px + 24, y);
  fill(ffOk ? C_OP : C_BRK); textFont(fMono); textSize(10.5);
  String fp = ffOk ? ffmpegPath : "not found — video loading and export need it";
  if (fp.length() > 56) fp = "…" + fp.substring(fp.length() - 55);
  text(fp, px + 24, y + 20);
  if (button(ffOk ? "Change…" : "Locate ffmpeg.exe…", px + pw - 176, y - 4, 152, 28, !ffOk))
    selectInput("Where is ffmpeg.exe?", "ffmpegPicked");
  if (button("Test", px + pw - 262, y - 4, 76, 28, false)) {
    if (!busy) { busy = true; thread("ffmpegVersionThread"); }
  }
  fill(INK2); textFont(fReg); textSize(11);
  text(ffmpegVersion.length() > 0 ? ffmpegVersion
       : "No ffmpeg yet? gyan.dev/ffmpeg/builds → \"essentials\" zip → unzip → bin\\ffmpeg.exe",
       px + 24, y + 36);

  // ---- python ----
  y += 74;
  boolean pyOk = findPythonExe() != null;
  fill(INK); textFont(fBold); textSize(14); text("Python", px + 24, y);
  fill(pyOk ? C_OP : C_BRK); textFont(fMono); textSize(10.5);
  String pp = pyOk ? pythonPath : "not found — needed to convert rlogs";
  if (pp.length() > 56) pp = "…" + pp.substring(pp.length() - 55);
  text(pp, px + 24, y + 20);
  if (button(pyOk ? "Change…" : "Locate python.exe…", px + pw - 176, y - 4, 152, 28, !pyOk))
    selectInput("Where is python.exe?", "pythonPicked");

  // ---- packages ----
  y += 62;
  fill(INK); textFont(fBold); textSize(14); text("Converter packages", px + 24, y);
  fill(pkgStatus.startsWith("all three") || pkgStatus.startsWith("installed") ? C_OP : INK2);
  textFont(fMono); textSize(10.5);
  text(pkgStatus.length() > 0 ? pkgStatus : "pycapnp · zstandard · cantools", px + 24, y + 20);
  if (button("Check", px + pw - 262, y - 4, 76, 28, false)) {
    if (!busy) { busy = true; thread("checkPackagesThread"); }
  }
  if (button("Install", px + pw - 176, y - 4, 152, 28, true)) {
    if (!busy) { busy = true; thread("installPackagesThread"); }
  }

  // ---- close ----
  if (button("Close", px + pw - 112, py + ph - 48, 88, 32, false)) showSetupDialog = false;

  inModal = false;
}
