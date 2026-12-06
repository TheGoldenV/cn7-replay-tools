/* Signal catalog — what can be put on screen, how it's formatted and coloured.
   Only signals actually present in the loaded CSV are shown in the panel.      */

final int NUM = 0, BOOL = 1, STR = 2;

// colour roles
final int R_NONE = 0, R_OP = 1, R_DRV = 2, R_BRK = 3, R_MADS = 4, R_STATE = 5;

color[] PALETTE = {
  color(0),                 // 0 = auto (by state) — never drawn directly
  color(255, 255, 255),
  color(52, 224, 161),      // openpilot
  color(255, 166, 41),      // driver
  color(255, 95, 95),       // brake
  color(90, 200, 255),      // MADS
  color(255, 216, 77)       // amber
};
String[] PALETTE_NAMES = { "auto", "white", "op", "driver", "brake", "mads", "amber" };

class Sig {
  String key, label, unit, group, onTxt = "ON", offTxt = "—";
  int dec, kind, role;
  /* Inversion is per tab. One channel can be flipped in Visualisation and left
     alone in 3D, because the two tabs are different instruments: in 3D the
     steered wheels are drawn against the model's own road geometry, which no
     inversion touches, so a wrong sign there is obvious. Over the footage it is
     not. Keeping one global flag forced the tabs to agree when they don't. */
  boolean[] inv = new boolean[3];   // indexed by mode: 0 stats, 1 vis, 2 3D
  boolean signed = false;     // does this channel ever go negative in this log?
  Sig(String key, String label, String unit, int dec, String group, int kind, int role) {
    this.key = key; this.label = label; this.unit = unit; this.dec = dec;
    this.group = group; this.kind = kind; this.role = role;
  }
  Sig on(String a, String b) { onTxt = a; offTxt = b; return this; }
}

ArrayList<Sig> catalog = new ArrayList<Sig>();   // everything we know how to show
ArrayList<Sig> sigs = new ArrayList<Sig>();      // the subset present in this CSV

void add(String k, String l, String u, int d, String g, int kind, int role) {
  catalog.add(new Sig(k, l, u, d, g, kind, role));
}
void addB(String k, String l, String g, int role, String on, String off) {
  catalog.add(new Sig(k, l, "", 0, g, BOOL, role).on(on, off));
}

void buildCatalog() {
  add("speedKph",        "Speed",            "km/h", 0, "Speed", NUM, R_NONE);
  add("clusterKph",      "Cluster speed",    "km/h", 0, "Speed", NUM, R_NONE);
  add("setSpeedKph",     "Set speed",        "km/h", 0, "Speed", NUM, R_OP);
  add("whlFL",           "Wheel FL",         "km/h", 1, "Speed", NUM, R_NONE);
  add("whlFR",           "Wheel FR",         "km/h", 1, "Speed", NUM, R_NONE);
  add("whlRL",           "Wheel RL",         "km/h", 1, "Speed", NUM, R_NONE);
  add("whlRR",           "Wheel RR",         "km/h", 1, "Speed", NUM, R_NONE);

  add("pedalPct",        "Accelerator",      "%",    0, "Your inputs", NUM, R_DRV);
  add("throttlePct",     "Throttle plate",   "%",    0, "Your inputs", NUM, R_DRV);
  add("brakeBar",        "Brake pressure",   "bar",  1, "Your inputs", NUM, R_BRK);
  add("driverBrakePctCan","Brake effort",    "%",    0, "Your inputs", NUM, R_BRK);
  addB("gasPressed",     "Gas pedal",            "Your inputs", R_DRV,  "GAS", "—");
  addB("brakePressed",   "Brake pedal",          "Your inputs", R_BRK,  "BRAKE", "—");
  addB("steeringPressed","Hands on wheel",       "Your inputs", R_DRV,  "HANDS ON", "—");

  add("whoDrivesLong",   "Longitudinal",     "",     0, "Who's driving", STR, R_STATE);
  add("steerSource",     "Steering",         "",     0, "Who's driving", STR, R_STATE);
  add("madsState",       "MADS state",       "",     0, "Who's driving", STR, R_STATE);
  addB("engaged",        "openpilot engaged",    "Who's driving", R_OP,   "ENGAGED", "OFF");
  addB("madsActive",     "MADS active",          "Who's driving", R_MADS, "MADS", "—");
  addB("latActive",      "Lateral control",      "Who's driving", R_MADS, "LAT ON", "LAT OFF");
  addB("longActive",     "Longitudinal ctrl",    "Who's driving", R_OP,   "LONG ON", "LONG OFF");
  addB("cruiseEnabled",  "Cruise enabled",       "Who's driving", R_OP,   "ACC", "—");
  addB("experimentalMode","Experimental mode",   "Who's driving", R_OP,   "E2E", "—");
  add("personality",     "Personality",      "",     0, "Who's driving", STR, R_NONE);

  add("opAccelCmd",      "ACC accelerate",   "m/s²", 2, "openpilot demand", NUM, R_OP);
  add("opBrakeCmd",      "ACC brake",        "m/s²", 2, "openpilot demand", NUM, R_OP);
  add("cmdAccel",        "Accel command",    "m/s²", 2, "openpilot demand", NUM, R_OP);
  add("longControlState","Long state",       "",     0, "openpilot demand", STR, R_NONE);

  add("steeringAngleDeg","Steering angle",   "°",    1, "Steering", NUM, R_NONE);
  add("steeringRateDeg", "Steering rate",    "°/s",  0, "Steering", NUM, R_NONE);
  add("steeringTorque",  "Driver torque",    "",     0, "Steering", NUM, R_DRV);
  add("steeringTorqueEps","EPS torque",      "",     1, "Steering", NUM, R_NONE);
  add("cmdTorque",       "Torque target",    "",     2, "Steering", NUM, R_MADS);
  add("outTorque",       "Torque applied",   "",     2, "Steering", NUM, R_OP);
  add("cmdSteeringAngleDeg","Angle command", "°",    1, "Steering", NUM, R_OP);

  add("lateralG",        "Lateral G",        "g",    2, "Dynamics", NUM, R_NONE);
  add("accelG",          "Longitudinal G",   "g",    2, "Dynamics", NUM, R_NONE);
  add("yawRateCar",      "Yaw rate",         "°/s",  1, "Dynamics", NUM, R_NONE);
  add("latAccelCar",     "Lateral accel",    "m/s²", 2, "Dynamics", NUM, R_NONE);
  add("longAccelCar",    "Long. accel",      "m/s²", 2, "Dynamics", NUM, R_NONE);
  add("desLatAccel",     "Des lat",          "m/s²", 2, "Dynamics", NUM, R_OP);
  add("actLatAccel",     "Act lat",          "m/s²", 2, "Dynamics", NUM, R_NONE);
  add("curvature",       "Curvature",        "",     4, "Dynamics", NUM, R_NONE);
  add("desiredCurvature","Desired curvature","",     4, "Dynamics", NUM, R_OP);

  add("leadDRel",        "Lead distance",    "m",    1, "Lead car", NUM, R_OP);
  add("leadVRel",        "Closing speed",    "m/s",  1, "Lead car", NUM, R_OP);
  addB("leadPresent",    "Lead detected",        "Lead car", R_OP, "LEAD", "—");

  addB("leftBlinker",    "Left blinker",         "Car state", R_DRV, "<<", "—");
  addB("rightBlinker",   "Right blinker",        "Car state", R_DRV, ">>", "—");
  addB("standstill",     "Standstill",           "Car state", R_NONE, "STOPPED", "—");
  add("gear",            "Gear",             "",     0, "Car state", STR, R_NONE);
  add("alertText1",      "Alert",            "",     0, "Car state", STR, R_NONE);

  add("lat",             "Latitude",         "°",    5, "Position", NUM, R_NONE);
  add("lon",             "Longitude",        "°",    5, "Position", NUM, R_NONE);
  add("bearingDeg",      "Heading",          "°",    0, "Position", NUM, R_NONE);
  add("alt",             "Altitude",         "m",    0, "Position", NUM, R_NONE);
  add("t",               "Segment time",     "s",    2, "Position", NUM, R_NONE);
}

/* keep only the signals this CSV actually contains.

   Also work out which numeric channels ever go negative: those are the ones
   worth printing a leading + on, because the sign is the information. Speed and
   lead distance are not, and "+40 km/h" just reads as noise. */
void filterCatalogToTable() {
  sigs.clear();
  if (telem == null) return;
  String[] cols = telem.getColumnTitles();
  for (Sig s : catalog) {
    for (String c : cols) {
      if (c.equals(s.key)) { sigs.add(s); break; }
    }
  }
  for (Sig s : sigs) {
    s.signed = false;
    if (s.kind != NUM) continue;
    for (int r = 0; r < nRows; r++) {
      float v = telem.getFloat(r, s.key);
      if (!Float.isNaN(v) && v < 0) { s.signed = true; break; }
    }
  }
}

Sig sigByKey(String k) {
  for (Sig s : sigs) if (s.key.equals(k)) return s;
  return null;
}

boolean inverted(Sig s) { return s != null && s.inv[constrain(mode, 0, 2)]; }

boolean anyInverted() {
  for (Sig s : sigs) if (inverted(s)) return true;
  return false;
}

String valueOf(Sig s, int row) {
  if (telem == null || row < 0 || row >= nRows) return "—";
  if (s.kind == BOOL) {
    String v = telem.getString(row, s.key);
    return (v != null && (v.equals("True") || v.equals("true") || v.equals("1"))) ? s.onTxt : s.offTxt;
  }
  if (s.kind == STR) {
    String v = telem.getString(row, s.key);
    return (v == null || v.length() == 0) ? "—" : v.toUpperCase();
  }
  float v = telem.getFloat(row, s.key);
  if (Float.isNaN(v)) return "—";          // column absent for this frame
  if (inverted(s)) v = -v;
  if (s.dec <= 0) return str(round(v));    // nf(v,0,0) leaves the full float
  return nf(v, 0, s.dec);
}

color colorOf(Sig s, int row) {
  switch (s.role) {
    case R_OP:   return C_OP;
    case R_DRV:  return C_DRV;
    case R_BRK:  return C_BRK;
    case R_MADS: return C_MADS;
    case R_STATE:
      String v = valueOf(s, row);
      if (v.startsWith("DRIVER-BRAKE")) return C_BRK;
      if (v.startsWith("DRIVER"))       return C_DRV;
      if (v.startsWith("OP"))           return C_OP;
      if (v.equals("OPENPILOT") || v.equals("ENABLED")) return C_MADS;
      if (v.equals("OVERRIDING"))       return C_DRV;
      return C_IDLE;
  }
  return color(255);
}
