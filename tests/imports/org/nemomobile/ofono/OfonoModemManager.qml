import QtQuick 2.0

/// Test stand-in for libqofonoext's OfonoModemManager (org.nemomobile.ofono),
/// oFono's view of the SIM slots. Not valid until a test says so, so the
/// Phone app falls back to QOfono's first modem as on an oFono without it.
QtObject {
    property bool valid: false
    property var availableModems: []
    property var presentSims: []
    property string defaultVoiceModem: ""
    property string defaultDataModem: ""
}
