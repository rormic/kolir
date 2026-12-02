import QtQuick
import Quickshell.Io
import "../../services"
import "../../services/vpn/Profiles.js" as Profiles

// nmcli-backed state and processes for the Internet page. The page instantiates
// exactly one controller and binds its UI to these properties; ownership stays
// inside the page, so polling can follow page visibility.
Item {
    id: root

    // Mirrors the owning page's visibility.
    property bool active: false

    // The page owns the form state transitions; the controller asks for a
    // reset when a connection succeeds or Wi-Fi is turned off.
    signal resetRequested()

    // ── State ──────────────────────────────────────────────────────────────
    property bool wifiEnabled: false
    property bool hasWifiDevice: false
    property string wifiDevice: ""
    property string activeWifi: ""
    property string ethernetState: "Unavailable"
    property string ethernetConnection: ""
    property string ethernetDevice: ""
    property string ethernetMac: ""
    property string ethernetSpeed: ""
    property string ethernetIp4: ""
    property string ethernetGateway4: ""
    property string ethernetDns: ""
    property string ethernetIp6: ""
    property bool ethernetDetailsExpanded: false
    // Manual DNS the ethernet profile carries. Empty means the connection
    // follows the resolvers the network hands out; `ethernetDns` above is the
    // live list either way.
    property string ethernetDnsProfile: ""
    property bool ethernetDnsEditing: false
    property string ethernetDnsError: ""
    property string ethernetError: ""
    // Connected Wi-Fi details. The address block comes from
    // `nmcli device show <wifiDev>`, while SSID/BSSID/signal/channel/rate come
    // from the scanned entry marked IN-USE.
    property string wifiSsid: ""
    property string wifiBssid: ""
    property string wifiSecurity: ""
    property int wifiSignal: 0
    property string wifiChannel: ""
    property string wifiRate: ""
    property string wifiMac: ""
    property string wifiIp4: ""
    property string wifiGateway4: ""
    property string wifiDns: ""
    property string wifiIp6: ""
    property string wifiDnsProfile: ""
    property bool wifiDnsEditing: false
    property string wifiDnsError: ""
    property bool wifiDetailsExpanded: false
    // Connected network shared as a QR code. The secret is read from
    // NetworkManager and the matrix from scripts/wifi-qr.py only while the
    // share block is open; the password never outlives the encoder call.
    property bool wifiShareOpen: false
    // "idle" | "loading" | "ready" | "password" | "enterprise" | "error"
    property string wifiShareState: "idle"
    property var wifiShare: null
    property string wifiShareError: ""
    property bool wifiShareHidden: false
    property bool scanning: false
    property bool busy: false
    property string lastError: ""
    // One DNS save at a time. `dnsKind` is "wifi" or "ethernet" while it runs,
    // so only the card that started it shows the spinner.
    property bool dnsBusy: false
    property string dnsKind: ""

    // Set when the user flips the radio on: the cached list is read as soon as
    // the radio reports enabled, then a real scan is requested while
    // NetworkManager's scan window is still closed (see enableScanTimer). The
    // whole chain runs with `scanning` on, so the Refresh button shows it.
    property bool enableScanPending: false
    property int enableScanRemaining: 0
    readonly property int enableScanDelay: 2000
    readonly property int enableScanRetryDelay: 2500
    readonly property int enableScanAttempts: 6

    property var wifiNetworks: []
    property var savedWifi: ({})

    // Password / hidden forms
    property string formMode: "" // "", "password", "hidden"
    property var formNetwork: null
    property string formSsid: ""
    property string formPassword: ""
    property bool formShowPassword: false
    property bool formBusy: false
    property string formError: ""
    property int formSecurityIndex: 1 // 0 open, 1 WPA/WPA2

    readonly property bool wifiConnected: activeWifi !== ""

    function isSecure(sec) {
        return !!sec && sec !== "" && sec !== "--";
    }

    // Single source for the scanned Wi-Fi fields, so every refresh asks for the
    // same columns (indexes 0…8 are consumed in scanProc).
    function wifiScanCommand(rescan) {
        return [
            "nmcli", "-t",
            "-f", "IN-USE,SSID,SECURITY,SIGNAL,BSSID,DEVICE,CHAN,FREQ,RATE",
            "device", "wifi", "list",
            "--rescan", rescan ? "yes" : "no"
        ];
    }

    // "36" + "5180 MHz" -> "36 · 5.18 GHz"; either half stands alone.
    function channelLabel(channel, frequency) {
        const mhz = parseInt(frequency, 10) || 0;
        const ghz = mhz > 0 ? (mhz / 1000).toFixed(2) + " GHz" : "";
        if (channel && ghz)
            return channel + " · " + ghz;
        return channel || ghz;
    }

    // ── DNS ────────────────────────────────────────────────────────────────
    // `nmcli -t -f ipv4.dns,ipv6.dns connection show <id>` is the profile's
    // manual lists; the live resolvers above come from `device show` and also
    // include what DHCP handed out. Both are read so the row can tell the two
    // apart.
    function refreshDnsProfiles() {
        if (root.ethernetConnection !== "" && !ethDnsProc.running) {
            ethDnsProc.buffer = "";
            ethDnsProc.command = [
                "nmcli", "-t", "-f", "ipv4.dns,ipv6.dns", "connection", "show",
                root.ethernetConnection
            ];
            ethDnsProc.running = true;
        }
        if (root.activeWifi !== "" && !wifiDnsProc.running) {
            wifiDnsProc.buffer = "";
            wifiDnsProc.command = [
                "nmcli", "-t", "-f", "ipv4.dns,ipv6.dns", "connection", "show",
                root.activeWifi
            ];
            wifiDnsProc.running = true;
        }
    }

    function dnsConnection(kind) {
        return kind === "wifi" ? root.activeWifi : root.ethernetConnection;
    }

    function dnsDevice(kind) {
        return kind === "wifi" ? root.wifiDevice : root.ethernetDevice;
    }

    function setDnsError(kind, message) {
        if (kind === "wifi")
            root.wifiDnsError = message;
        else
            root.ethernetDnsError = message;
    }

    function firstLine(text) {
        const lines = String(text || "").split("\n");
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i].trim();
            if (line !== "")
                return line;
        }
        return "";
    }

    // Both forms are never open together: one editable DNS row at a time keeps
    // the single busy flag unambiguous.
    function startDnsEdit(kind) {
        root.wifiDnsEditing = kind === "wifi";
        root.ethernetDnsEditing = kind === "ethernet";
        root.wifiDnsError = "";
        root.ethernetDnsError = "";
    }

    function cancelDnsEdit(kind) {
        if (kind === "wifi")
            root.wifiDnsEditing = false;
        else
            root.ethernetDnsEditing = false;
        root.setDnsError(kind, "");
    }

    // Empty text means "automatic": the manual lists and both ignore-auto-dns
    // flags are cleared, so the network's DNS comes back. A manual list is
    // written per address family, because nmcli keeps one list per family.
    function applyDns(kind, text) {
        if (root.dnsBusy)
            return;

        const connection = root.dnsConnection(kind);
        if (connection === "") {
            root.setDnsError(kind, "No connection to change.");
            return;
        }

        const invalid = Profiles.invalidDnsEntry(text);
        if (invalid !== "") {
            root.setDnsError(kind, invalid + " is not an IP address.");
            return;
        }

        const lists = Profiles.dnsFamilyLists(text);
        root.setDnsError(kind, "");
        if (kind === "ethernet")
            root.ethernetError = "";
        root.dnsKind = kind;
        root.dnsBusy = true;
        dnsProc.buffer = "";
        dnsProc.command = [
            "nmcli", "connection", "modify", connection,
            "ipv4.dns", lists.ipv4,
            "ipv4.ignore-auto-dns", lists.ipv4 === "" ? "no" : "yes",
            "ipv6.dns", lists.ipv6,
            "ipv6.ignore-auto-dns", lists.ipv6 === "" ? "no" : "yes"
        ];
        dnsProc.running = true;
    }

    // The profile is written; an active link gets a reapply instead of a
    // reconnect, which is what makes the new resolvers live without dropping
    // the connection.
    function finishDns(kind) {
        root.dnsBusy = false;
        root.dnsKind = "";
        if (kind === "wifi") {
            root.wifiDnsEditing = false;
            root.wifiDnsError = "";
        } else {
            root.ethernetDnsEditing = false;
            root.ethernetDnsError = "";
        }
        root.refreshAll(false);
    }

    function clearWifiDetails() {
        root.wifiSsid = "";
        root.wifiBssid = "";
        root.wifiSecurity = "";
        root.wifiSignal = 0;
        root.wifiChannel = "";
        root.wifiRate = "";
        root.wifiMac = "";
        root.wifiIp4 = "";
        root.wifiGateway4 = "";
        root.wifiDns = "";
        root.wifiIp6 = "";
        root.wifiDnsProfile = "";
        root.wifiDnsEditing = false;
        root.wifiDnsError = "";
        root.wifiDetailsExpanded = false;
        root.closeWifiShare();
    }

    // ── Wi-Fi sharing (QR) ──────────────────────────────────────────────────
    // The share block asks for the connected network as a QR matrix: nmcli
    // returns the saved secret, scripts/wifi-qr.py turns it into modules. The
    // password only travels through the helper's stdin and is dropped from the
    // buffer as soon as the helper has it.
    function setWifiShareOpen(open) {
        if (!open) {
            root.closeWifiShare();
            return;
        }
        if (root.wifiShareOpen
                && (root.wifiShareState === "ready" || root.wifiShareState === "loading"))
            return;
        root.wifiShareOpen = true;
        root.loadWifiShare();
    }

    function closeWifiShare() {
        root.wifiShareOpen = false;
        root.wifiShareState = "idle";
        root.wifiShare = null;
        root.wifiShareError = "";
    }

    // `T:` value of the QR payload, from the profile's key management.
    // Enterprise networks need a username and a certificate, so they cannot be
    // carried by a password QR at all.
    function shareSecurityForKeyMgmt(keyMgmt) {
        const value = (keyMgmt || "").trim().toLowerCase();
        if (value === "" || value === "none")
            return "nopass";
        if (value === "wep")
            return "WEP";
        if (value === "wpa-eap" || value === "ieee8021x")
            return "";
        return "WPA";
    }

    // Same mapping from the scanned security string, for the case where
    // NetworkManager refuses to hand out the profile's own fields.
    function shareSecurityForScan(security) {
        const value = (security || "").trim().toLowerCase();
        if (value === "" || value === "--")
            return "nopass";
        if (value.indexOf("802.1x") >= 0)
            return "";
        if (value.indexOf("wep") >= 0)
            return "WEP";
        return "WPA";
    }

    function loadWifiShare() {
        if (wifiSecretProc.running || wifiQrProc.running)
            return;
        if (!root.wifiConnected) {
            root.wifiShareState = "error";
            root.wifiShareError = "Not connected to a network.";
            return;
        }
        root.wifiShareState = "loading";
        root.wifiShare = null;
        root.wifiShareError = "";
        root.wifiShareHidden = false;
        wifiSecretProc.buffer = "";
        wifiSecretProc.command = [
            "nmcli", "-s", "-g",
            "802-11-wireless-security.psk,802-11-wireless-security.key-mgmt,802-11-wireless.hidden",
            "connection", "show", root.activeWifi
        ];
        wifiSecretProc.running = true;
    }

    // `nmcli -g` prints one line per requested field, in order, and an empty
    // line for a field the profile does not set. A PSK can contain a colon but
    // never a newline, so the line position is stable.
    function handleWifiSecret(code) {
        const lines = wifiSecretProc.buffer.split("\n");
        wifiSecretProc.buffer = "";
        const psk = (lines[0] || "").replace(/\r$/, "");
        const keyMgmt = (lines[1] || "").trim();
        root.wifiShareHidden = (lines[2] || "").trim() === "yes";

        const security = code === 0
            ? root.shareSecurityForKeyMgmt(keyMgmt)
            : root.shareSecurityForScan(root.wifiSecurity);
        if (security === "") {
            root.wifiShareState = "enterprise";
            root.wifiShareError = "Enterprise networks cannot be shared with a QR code.";
            return;
        }
        if (security !== "nopass" && !psk) {
            root.wifiShareState = "password";
            root.wifiShareError = code === 0
                ? "NetworkManager has no saved password for this network."
                : "NetworkManager did not return the saved password.";
            return;
        }
        root.encodeWifiShare(psk, security);
    }

    function submitWifiSharePassword(password) {
        if (!password || wifiQrProc.running)
            return;
        const security = root.shareSecurityForScan(root.wifiSecurity);
        root.encodeWifiShare(password, security === "" ? "WPA" : security);
    }

    function encodeWifiShare(password, security) {
        if (wifiQrProc.running)
            return;
        root.wifiShareState = "loading";
        root.wifiShare = null;
        root.wifiShareError = "";
        wifiQrProc.buffer = "";
        wifiQrProc.message = "";
        wifiQrProc.request = JSON.stringify({
            ssid: root.wifiSsid || root.activeWifi,
            password: password,
            security: security,
            hidden: root.wifiShareHidden
        });
        wifiQrProc.running = true;
    }

    function handleWifiShareCode(code) {
        const text = wifiQrProc.buffer;
        const message = wifiQrProc.message;
        wifiQrProc.buffer = "";
        wifiQrProc.message = "";
        // Drop the request (and with it the password) right after the run.
        wifiQrProc.request = "";
        let parsed = null;
        try {
            parsed = JSON.parse(text);
        } catch (error) {
            parsed = null;
        }
        if (code !== 0 || !parsed || !parsed.ok
                || !parsed.matrix || parsed.matrix.length === 0) {
            root.wifiShareState = "error";
            root.wifiShareError = (parsed && parsed.error)
                || message.trim().split("\n")[0]
                || "Could not generate the QR code.";
            return;
        }
        root.wifiShare = parsed;
        root.wifiShareState = "ready";
        root.wifiShareError = "";
    }

    // Parses `nmcli -t device show <dev>` once for both cards; the ethernet-only
    // keys (speed, carrier) stay unused on the Wi-Fi side.
    function parseDeviceDetails(text) {
        const lines = text.split("\n");
        const out = {
            mac: "", speed: "", carrier: "",
            ip4: "", gateway4: "", dns: [], ip6: []
        };
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            if (!line) continue;
            const idx = line.indexOf(":");
            if (idx < 0) continue;
            const key = line.slice(0, idx);
            const val = Profiles.unescapeTerse(line.slice(idx + 1));
            if (key === "GENERAL.HWADDR") out.mac = val;
            else if (key === "ETHERNET.SPEED") out.speed = val;
            else if (key === "WIRED-PROPERTIES.CARRIER") out.carrier = val;
            else if (key.indexOf("IP4.ADDRESS") === 0 && !out.ip4) out.ip4 = val;
            else if (key === "IP4.GATEWAY" && val && val !== "--") out.gateway4 = val;
            else if (key.indexOf("IP4.DNS") === 0 && val) out.dns.push(val);
            else if (key.indexOf("IP6.ADDRESS") === 0 && out.ip6.length < 1 && val) out.ip6.push(val);
        }
        return out;
    }

    function parseNmcli(text) {
        const lines = text.split("\n").filter(l => l.length > 0);
        return lines.map(line => {
            const out = [];
            let cur = "";
            let esc = false;
            for (let i = 0; i < line.length; i++) {
                const ch = line[i];
                if (esc) {
                    cur += ch;
                    esc = false;
                } else if (ch === "\\") {
                    esc = true;
                } else if (ch === ":") {
                    out.push(cur);
                    cur = "";
                } else {
                    cur += ch;
                }
            }
            out.push(cur);
            return out;
        });
    }

    function refreshAll(rescan) {
        root.lastError = "";
        radioProc.buffer = "";
        radioProc.running = true;
        statusProc.buffer = "";
        statusProc.running = true;
        savedProc.buffer = "";
        savedProc.running = true;
        // A scan already in flight owns its command and buffer: rewriting them
        // here would drop the rows it has collected so far.
        if ((root.wifiEnabled || rescan) && !scanProc.running) {
            scanProc.buffer = "";
            scanProc.message = "";
            scanProc.rescan = rescan;
            scanProc.command = root.wifiScanCommand(rescan);
            scanProc.running = true;
            if (rescan)
                root.scanning = true;
        }
        if (root.ethernetDevice) {
            ethDetailProc.buffer = "";
            ethDetailProc.command = ["nmcli", "-t", "device", "show", root.ethernetDevice];
            if (!ethDetailProc.running)
                ethDetailProc.running = true;
        }
        if (root.wifiConnected && root.wifiDevice) {
            wifiDetailProc.buffer = "";
            wifiDetailProc.command = ["nmcli", "-t", "device", "show", root.wifiDevice];
            if (!wifiDetailProc.running)
                wifiDetailProc.running = true;
        }
        root.refreshDnsProfiles();
    }

    // Drops the pending post-enable rescan (radio off, page hidden, or the
    // radio command never reported enabled).
    function cancelEnableScan() {
        root.enableScanPending = false;
        root.enableScanRemaining = 0;
        enableScanTimer.stop();
        root.scanning = false;
    }

    // The radio just answered: read the cached list at once and, when the user
    // turned it on, queue a real scan for after NetworkManager's scan window.
    function handleRadioDone(code) {
        if (code === 0)
            root.wifiEnabled = radioProc.buffer.trim() === "enabled";
        radioProc.buffer = "";
        if (!root.wifiEnabled) {
            root.wifiNetworks = [];
            root.cancelEnableScan();
            return;
        }
        if (!root.active)
            return;
        root.refreshScan(false);
        if (root.enableScanPending) {
            root.enableScanPending = false;
            root.enableScanRemaining = root.enableScanAttempts;
            enableScanTimer.interval = root.enableScanDelay;
            enableScanTimer.restart();
        }
    }

    // Starts a scan unless one is already running. `rescan` asks NetworkManager
    // for a fresh scan instead of its cached access-point list.
    function refreshScan(rescan) {
        if (!root.active || !root.wifiEnabled || scanProc.running)
            return;
        scanProc.buffer = "";
        scanProc.message = "";
        scanProc.rescan = rescan;
        scanProc.command = root.wifiScanCommand(rescan);
        scanProc.running = true;
        if (rescan)
            root.scanning = true;
    }

    function connectNetwork(net) {
        if (!net)
            return;
        root.lastError = "";
        if (net.connected) {
            actionProc.buffer = "";
            actionProc.command = ["nmcli", "device", "disconnect", net.device || root.wifiDevice];
            actionProc.running = true;
            root.busy = true;
            return;
        }
        if (root.isSecure(net.security) && !root.savedWifi[net.ssid]) {
            root.formMode = "password";
            root.formNetwork = net;
            root.formSsid = net.ssid;
            root.formPassword = "";
            root.formShowPassword = false;
            root.formError = "";
            return;
        }
        actionProc.buffer = "";
        actionProc.command = ["nmcli", "device", "wifi", "connect", net.ssid];
        if (net.bssid)
            actionProc.command = actionProc.command.concat(["bssid", net.bssid]);
        actionProc.running = true;
        root.busy = true;
    }

    function setWifiEnabled(enabled) {
        actionProc.buffer = "";
        actionProc.command = ["nmcli", "radio", "wifi", enabled ? "on" : "off"];
        actionProc.running = true;
        root.busy = true;
        if (enabled) {
            root.enableScanPending = true;
            // The chain may wait for NetworkManager's scan window, so the
            // Refresh button has to look busy from the moment the switch moves.
            root.scanning = true;
        } else {
            root.cancelEnableScan();
            root.resetRequested();
        }
    }

    function forgetNetwork(net) {
        if (!net || !net.ssid)
            return;
        root.lastError = "";
        actionProc.buffer = "";
        actionProc.command = ["nmcli", "connection", "delete", net.ssid];
        actionProc.running = true;
        root.busy = true;
    }

    function submitPasswordForm() {
        if (!formNetwork || formBusy)
            return;
        root.formError = "";
        root.formBusy = true;
        formProc.buffer = "";
        formProc.command = ["nmcli", "device", "wifi", "connect", formNetwork.ssid, "password", formPassword];
        if (formNetwork.bssid)
            formProc.command = formProc.command.concat(["bssid", formNetwork.bssid]);
        formProc.running = true;
    }

    function submitHiddenForm() {
        if (!formSsid || formBusy)
            return;
        root.formError = "";
        root.formBusy = true;
        formProc.buffer = "";
        const cmd = ["nmcli", "device", "wifi", "connect", formSsid, "hidden", "yes"];
        if (formSecurityIndex === 1)
            cmd.push("password", formPassword);
        formProc.command = cmd;
        formProc.running = true;
    }

    Component.onCompleted: refreshAll(false)
    onActiveChanged: {
        if (active) {
            refreshDelay.restart();
        } else {
            refreshDelay.stop();
            root.cancelEnableScan();
            root.resetRequested();
            root.closeWifiShare();
            root.wifiDnsEditing = false;
            root.ethernetDnsEditing = false;
            root.wifiDnsError = "";
            root.ethernetDnsError = "";
        }
    }

    // Defer the first nmcli refresh until the page transition has finished,
    // so process startup doesn't compete with animation frames.
    Timer {
        id: refreshDelay
        interval: 200
        onTriggered: if (root.active) root.refreshAll(false)
    }

    // NetworkManager refuses a scan within 10 s of the previous one
    // ("Scanning not allowed immediately following previous scan") and usually
    // starts one itself when the radio comes up, so the post-enable rescan is
    // attempted early and retried until the window opens. Rejections keep the
    // Refresh button busy; the cached list stays on screen meanwhile.
    Timer {
        id: enableScanTimer
        interval: root.enableScanDelay
        onTriggered: {
            if (scanProc.running || !root.active || !root.wifiEnabled) {
                if (!root.active || !root.wifiEnabled || root.enableScanRemaining <= 0) {
                    root.cancelEnableScan();
                    return;
                }
                enableScanTimer.interval = root.enableScanRetryDelay;
                enableScanTimer.restart();
                return;
            }
            root.refreshScan(true);
        }
    }

    Timer {
        interval: 10000
        repeat: true
        running: root.active && root.formMode === "" && !root.busy
        onTriggered: root.refreshAll(false)
    }

    // ── Processes ──────────────────────────────────────────────────────────
    Process {
        id: radioProc
        property string buffer: ""
        command: ["nmcli", "radio", "wifi"]
        stdout: SplitParser {
            onRead: line => radioProc.buffer += line + "\n"
        }
        onExited: code => root.handleRadioDone(code)
    }

    Process {
        id: statusProc
        property string buffer: ""
        command: ["nmcli", "-t", "-f", "TYPE,STATE,CONNECTION,DEVICE", "device", "status"]
        stdout: SplitParser {
            onRead: line => statusProc.buffer += line + "\n"
        }
        onExited: code => {
            if (code !== 0) {
                statusProc.buffer = "";
                return;
            }
            const rows = root.parseNmcli(statusProc.buffer);
            let ethState = "Unavailable"
            let ethConn = "";
            let ethDev = "";
            let wifiDev = "";
            let active = "";
            for (let i = 0; i < rows.length; i++) {
                const r = rows[i];
                const type = r[0] || "";
                const state = r[1] || "";
                const conn = r[2] || "";
                const dev = r[3] || "";
                if (type === "ethernet") {
                    if (state === "connected") {
                        ethState = "Connected";
                        ethConn = (conn && conn !== "--") ? conn : dev;
                        ethDev = dev;
                    } else if (ethState !== "Connected") {
                        ethState = state === "unavailable" ? "Unavailable" : "Disconnected";
                        ethConn = dev || ethConn;
                        if (!ethDev)
                            ethDev = dev;
                    }
                } else if (type === "wifi") {
                    wifiDev = dev;
                    if (state === "connected") {
                        active = (conn && conn !== "--") ? conn : "";
                    }
                }
            }
            const ethChanged = root.ethernetDevice !== ethDev;
            const wifiChanged = root.wifiDevice !== wifiDev;
            const activeChanged = root.activeWifi !== active;
            root.ethernetState = ethState;
            root.ethernetConnection = ethConn;
            root.ethernetDevice = ethDev;
            root.hasWifiDevice = wifiDev !== "";
            root.wifiDevice = wifiDev;
            root.activeWifi = active;
            statusProc.buffer = "";

            if (ethDev) {
                if (ethChanged || root.ethernetIp4 === "") {
                    ethDetailProc.buffer = "";
                    ethDetailProc.command = ["nmcli", "-t", "device", "show", ethDev];
                    if (!ethDetailProc.running)
                        ethDetailProc.running = true;
                }
            } else {
                root.ethernetMac = "";
                root.ethernetSpeed = "";
                root.ethernetIp4 = "";
                root.ethernetGateway4 = "";
                root.ethernetDns = "";
                root.ethernetIp6 = "";
                root.ethernetDnsProfile = "";
                root.ethernetDnsEditing = false;
                root.ethernetDnsError = "";
                root.ethernetError = "";
                root.ethernetDetailsExpanded = false;
            }

            if (active && wifiDev) {
                if (activeChanged || wifiChanged || root.wifiIp4 === "") {
                    wifiDetailProc.buffer = "";
                    wifiDetailProc.command = ["nmcli", "-t", "device", "show", wifiDev];
                    if (!wifiDetailProc.running)
                        wifiDetailProc.running = true;
                }
            } else {
                root.clearWifiDetails();
            }

            // The profile names are only known now, so the DNS read cannot ride
            // on refreshAll's first pass.
            root.refreshDnsProfiles();
        }
    }

    Process {
        id: savedProc
        property string buffer: ""
        command: ["nmcli", "-t", "-f", "NAME,TYPE", "connection", "show"]
        stdout: SplitParser {
            onRead: line => savedProc.buffer += line + "\n"
        }
        onExited: code => {
            if (code !== 0) {
                savedProc.buffer = "";
                return;
            }
            const rows = root.parseNmcli(savedProc.buffer);
            const map = {};
            for (let i = 0; i < rows.length; i++) {
                const r = rows[i];
                if ((r[1] || "") === "802-11-wireless" && r[0])
                    map[r[0]] = true;
            }
            root.savedWifi = map;
            savedProc.buffer = "";
        }
    }

    Process {
        id: scanProc
        property string buffer: ""
        property string message: ""
        // Whether this run asked for a fresh scan; only those belong to the
        // post-enable chain, so a cached poll read must not clear its counter.
        property bool rescan: false
        command: root.wifiScanCommand(false)
        stdout: SplitParser {
            onRead: line => scanProc.buffer += line + "\n"
        }
        stderr: SplitParser {
            onRead: line => scanProc.message += line + "\n"
        }
        onExited: code => {
            const message = scanProc.message.toLowerCase();
            const rescan = scanProc.rescan;
            scanProc.message = "";
            if (code !== 0) {
                scanProc.buffer = "";
                // The post-enable rescan can land on the scan NetworkManager
                // started itself; back off while the rate limit lets it pass.
                // The chain owns `scanning`, so a cached read never clears it.
                if (rescan && message.indexOf("not allowed") >= 0 && root.enableScanRemaining > 0) {
                    root.enableScanRemaining--;
                    if (root.enableScanRemaining > 0) {
                        enableScanTimer.interval = root.enableScanRetryDelay;
                        enableScanTimer.restart();
                        return;
                    }
                } else if (rescan) {
                    root.enableScanRemaining = 0;
                }
                if (root.enableScanRemaining === 0)
                    root.scanning = false;
                return;
            }
            if (rescan)
                root.enableScanRemaining = 0;
            if (root.enableScanRemaining === 0)
                root.scanning = false;
            const rows = root.parseNmcli(scanProc.buffer);
            const bySsid = {};
            const list = [];
            for (let i = 0; i < rows.length; i++) {
                const r = rows[i];
                const inUse = (r[0] || "").trim() === "*";
                const ssid = r[1] || "";
                const security = r[2] || "";
                const signal = parseInt(r[3] || "0", 10) || 0;
                const bssid = r[4] || "";
                const device = r[5] || root.wifiDevice;
                if (!ssid)
                    continue;
                const item = {
                    ssid: ssid,
                    security: security,
                    signal: signal,
                    bssid: bssid,
                    device: device,
                    channel: r[6] || "",
                    frequency: r[7] || "",
                    rate: r[8] || "",
                    connected: inUse,
                    saved: !!root.savedWifi[ssid]
                };
                const prev = bySsid[ssid];
                if (!prev) {
                    bySsid[ssid] = item;
                    list.push(item);
                } else {
                    if (item.connected || (!prev.connected && item.signal > prev.signal)) {
                        bySsid[ssid] = item;
                        const idx = list.indexOf(prev);
                        if (idx >= 0)
                            list[idx] = item;
                    }
                }
            }
            // refresh saved flags against latest map
            for (let j = 0; j < list.length; j++)
                list[j].saved = !!root.savedWifi[list[j].ssid] || list[j].connected;
            list.sort((a, b) => {
                if (a.connected !== b.connected) return a.connected ? -1 : 1;
                if (a.saved !== b.saved) return a.saved ? -1 : 1;
                return b.signal - a.signal;
            });
            // The IN-USE row is the access point the interface is associated
            // with, so it carries the SSID/BSSID/channel/rate the details show.
            let connectedItem = null;
            for (let k = 0; k < list.length; k++) {
                if (list[k].connected) {
                    connectedItem = list[k];
                    break;
                }
            }
            if (connectedItem) {
                root.wifiSsid = connectedItem.ssid;
                root.wifiBssid = connectedItem.bssid;
                root.wifiSecurity = connectedItem.security;
                root.wifiSignal = connectedItem.signal;
                root.wifiChannel = root.channelLabel(connectedItem.channel, connectedItem.frequency);
                root.wifiRate = connectedItem.rate;
            }
            root.wifiNetworks = list;
            scanProc.buffer = "";
        }
    }

    Process {
        id: actionProc
        property string buffer: ""
        stdout: SplitParser { onRead: line => actionProc.buffer += line + "\n" }
        stderr: SplitParser { onRead: line => actionProc.buffer += line + "\n" }
        onExited: code => {
            root.busy = false;
            if (code !== 0)
                root.lastError = actionProc.buffer.trim() || "Action failed"
            actionProc.buffer = "";
            root.refreshAll(false);
        }
    }

    Process {
        id: formProc
        property string buffer: ""
        stdout: SplitParser { onRead: line => formProc.buffer += line + "\n" }
        stderr: SplitParser { onRead: line => formProc.buffer += line + "\n" }
        onExited: code => {
            root.formBusy = false;
            if (code === 0) {
                root.resetRequested();
                root.refreshAll(false);
            } else {
                root.formError = formProc.buffer.trim() || "Failed to connect";
            }
            formProc.buffer = "";
        }
    }

    Process {
        id: ethDetailProc
        property string buffer: ""
        command: ["nmcli", "-t", "device", "show"]
        stdout: SplitParser { onRead: line => ethDetailProc.buffer += line + "\n" }
        onExited: code => {
            if (code !== 0) {
                ethDetailProc.buffer = "";
                return;
            }
            const detail = root.parseDeviceDetails(ethDetailProc.buffer);
            root.ethernetMac = detail.mac;
            if (detail.speed && detail.speed !== "unknown")
                root.ethernetSpeed = detail.speed + " Mb/s"
                    + (detail.carrier ? " · carrier: " + detail.carrier : "");
            else if (detail.carrier)
                root.ethernetSpeed = "carrier: " + detail.carrier;
            else
                root.ethernetSpeed = "";
            root.ethernetIp4 = detail.ip4;
            root.ethernetGateway4 = detail.gateway4;
            root.ethernetDns = detail.dns.join(", ");
            root.ethernetIp6 = detail.ip6.join(", ");
            ethDetailProc.buffer = "";
        }
    }

    Process {
        id: wifiDetailProc
        property string buffer: ""
        command: ["nmcli", "-t", "device", "show"]
        stdout: SplitParser { onRead: line => wifiDetailProc.buffer += line + "\n" }
        onExited: code => {
            if (code !== 0) {
                wifiDetailProc.buffer = "";
                return;
            }
            const detail = root.parseDeviceDetails(wifiDetailProc.buffer);
            root.wifiMac = detail.mac;
            root.wifiIp4 = detail.ip4;
            root.wifiGateway4 = detail.gateway4;
            root.wifiDns = detail.dns.join(", ");
            root.wifiIp6 = detail.ip6.join(", ");
            wifiDetailProc.buffer = "";
        }
    }

    // Manual DNS list of the active Wi-Fi profile. `-t` escapes `:` and `\`,
    // so an IPv6 server reaches Profiles.parseDnsSetting intact.
    Process {
        id: wifiDnsProc
        property string buffer: ""
        stdout: SplitParser { onRead: line => wifiDnsProc.buffer += line + "\n" }
        onExited: code => {
            if (code === 0)
                root.wifiDnsProfile = Profiles.parseDnsSetting(wifiDnsProc.buffer);
            wifiDnsProc.buffer = "";
        }
    }

    Process {
        id: ethDnsProc
        property string buffer: ""
        stdout: SplitParser { onRead: line => ethDnsProc.buffer += line + "\n" }
        onExited: code => {
            if (code === 0)
                root.ethernetDnsProfile = Profiles.parseDnsSetting(ethDnsProc.buffer);
            ethDnsProc.buffer = "";
        }
    }

    // Writes both families' lists, then reapplies the active device so the
    // resolvers change without a reconnect.
    Process {
        id: dnsProc
        property string buffer: ""
        stdout: SplitParser { onRead: line => dnsProc.buffer += line + "\n" }
        stderr: SplitParser { onRead: line => dnsProc.buffer += line + "\n" }
        onExited: code => {
            const kind = root.dnsKind;
            const device = root.dnsDevice(kind);
            if (code !== 0) {
                root.dnsBusy = false;
                root.dnsKind = "";
                root.setDnsError(kind, root.firstLine(dnsProc.buffer) || "Could not change DNS");
                dnsProc.buffer = "";
                return;
            }
            dnsProc.buffer = "";
            if (device === "") {
                root.finishDns(kind);
                return;
            }
            reapplyProc.buffer = "";
            reapplyProc.command = ["nmcli", "device", "reapply", device];
            reapplyProc.running = true;
        }
    }

    Process {
        id: reapplyProc
        property string buffer: ""
        stdout: SplitParser { onRead: line => reapplyProc.buffer += line + "\n" }
        stderr: SplitParser { onRead: line => reapplyProc.buffer += line + "\n" }
        onExited: code => {
            const kind = root.dnsKind;
            const message = code === 0 ? "" : root.firstLine(reapplyProc.buffer);
            reapplyProc.buffer = "";
            root.finishDns(kind);
            if (message === "")
                return;
            if (kind === "wifi")
                root.lastError = "Saved. " + message;
            else
                root.ethernetError = "Saved. " + message;
        }
    }

    // Saved secret of the connected profile. `-s` asks NetworkManager for the
    // PSK, `-g` keeps the answer to three lines (psk, key management, hidden).
    // A system-owned profile the session may not read fails here, which the
    // share block turns into its typed-password fallback.
    Process {
        id: wifiSecretProc
        property string buffer: ""
        command: ["nmcli", "-s", "-g", "802-11-wireless-security.psk", "connection", "show"]
        stdout: SplitParser { onRead: line => wifiSecretProc.buffer += line + "\n" }
        onExited: code => root.handleWifiSecret(code)
    }

    // QR encoder behind the share block. The request goes in on stdin as one
    // JSON line and the matrix comes back on stdout as one JSON object, so the
    // password never appears in the process arguments.
    Process {
        id: wifiQrProc
        property string buffer: ""
        property string message: ""
        property string request: ""
        command: ["python3", ShellPaths.wifiQrScript, "encode"]
        stdinEnabled: true
        stdout: SplitParser { onRead: line => wifiQrProc.buffer += line + "\n" }
        stderr: SplitParser { onRead: line => wifiQrProc.message += line + "\n" }
        onStarted: wifiQrProc.write(wifiQrProc.request + "\n")
        onExited: code => root.handleWifiShareCode(code)
    }
}
