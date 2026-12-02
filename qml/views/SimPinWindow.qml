/*
 * Copyright (C) 2015 Simon Busch <morphis@gravedo.de>
 * Copyright (C) 2026 WebOS Ports
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>
 */

import QtQuick 2.0
import QtQml
import QtQuick.Controls 2.0
import QtQuick.Layouts 1.0

import Eos.Window 0.1

import LunaNext.Common 0.1
import LuneOS.Service 1.0

import QOfono 0.2
import "../services"
import "../services/PinTypes.js" as PinTypes
import "../services/CallMessages.js" as CallMessages

WebOSWindow {
    id: simPinWindow

    property UiTheme appTheme
    property TelephonyManager telephonyManager
    property VoiceCallMgrWrapper voiceCallMgrWrapper

    width: Settings.displayWidth
    height: Settings.displayHeight
    color: simPinWindow.appTheme.backgroundColor
    windowType: "_WEBOS_WINDOW_TYPE_SYSTEM_UI"
    keepAlive: true

    Component.onCompleted: {
        simPinWindow.setWindowProperty("LuneOS_window", "pin");
    }

    property string _enteredPuk: ""
    property string _pinModemPath: ""
    property int _confirmedPinType
    property bool _showNeeded: false

    function _finished(success) {
        if (success) {
            _enteredPuk = "";
            pinInput.clear();
            pinInput.retrying = false;
            simPinWindow.close();
        }
    }

    function _handlePinComplete(error, message) {
        switch (error) {
        case OfonoSimManager.NotImplementedError:
        case OfonoSimManager.UnknownError:
            console.log("PIN operation failed: " + message);
            _statusMessage = CallMessages.pinFailureDefault;
            _finished(false);
            break;
        case OfonoSimManager.InProgressError:
            break;
        case OfonoSimManager.InvalidArgumentsError:
        case OfonoSimManager.InvalidFormatError:
            _statusMessage = CallMessages.pinFailure["badformat"];
            pinInput.clear();
            break;
        case OfonoSimManager.FailedError:
            // A wrong PUK must not silently take the first half of a PUK+PIN
            // pair with it -- start the pair over so the user is not left
            // entering a new PIN against a PUK the SIM already rejected.
            _statusMessage = simManager.isPukType(_confirmedPinType)
                                 ? CallMessages.pukFailure["incorrect"]
                                 : CallMessages.pinFailure["incorrect"];
            _enteredPuk = "";
            pinInput.retrying = true;
            pinInput.resetEntry();
            break;
        case OfonoSimManager.NoError:
            _statusMessage = "";
            _finished(true);
            break;
        }
    }

    property string _statusMessage: ""

    function _handleSimPermBlocked() {
        _statusMessage = qsTr("This SIM card is permanently blocked. Contact your network operator.");
    }

    /**
     * Which SIM is being asked about.
     *
     * One slot and the question answers itself. Two, and a card that says
     * "Enter PIN code" and nothing else is a card you cannot answer: both SIMs
     * have a PIN and only one of them is being asked for, and getting it wrong
     * spends an attempt off a SIM that was not even asking.
     *
     * The slot is the modem's place in ofono's list, which is the order the
     * hardware presents them in and so the order the slots are labelled in.
     * One-based, because the label on the phone is.
     */
    readonly property int _simSlot: {
        var modems = modemManager.modems;
        var path = _pinModemPath !== "" ? _pinModemPath : modemManager.defaultModem;

        for (var i = 0; i < modems.length; ++i) {
            if (modems[i] === path)
                return i + 1;
        }

        return 0;
    }

    /**
     * And who it belongs to, when that can be had.
     *
     * Most of what identifies a SIM is behind the very PIN being asked for:
     * the service provider name and the subscriber identity are both read out
     * of files the card will not open until it is unlocked, and a modem with a
     * locked SIM has not registered anywhere, so there is no network name
     * either. Either can turn up all the same -- on a PIN2 or a PUK prompt the
     * card is already open, and ofono may have kept what it read before -- so
     * both are asked, and the card simply leaves the line out when neither
     * answers.
     */
    readonly property string _simOperator: {
        if (simManager.serviceProviderName.length > 0)
            return simManager.serviceProviderName;

        return pinNetwork.name;
    }

    OfonoNetworkRegistration {
        id: pinNetwork
        modemPath: simManager.modemPath
    }

    // On a dual-SIM device ofono exposes one modem per slot and only the first
    // one is OfonoManager's default. A PIN on any other slot would never be
    // asked for, so watch every modem and point the prompt at whichever one is
    // waiting: an unlocked default modem must not hide a locked second SIM.
    function _updatePinModem() {
        for (var i = 0; i < simWatchers.count; i++) {
            var watcher = simWatchers.objectAt(i);
            if (watcher && watcher.valid && watcher.pinRequired !== OfonoSimManager.NoPin) {
                simPinWindow._pinModemPath = watcher.modemPath;
                return;
            }
        }

        simPinWindow._pinModemPath = "";
    }

    function _maybeShow() {
        if (simPinWindow.visible)
            return;

        if (simManager.pinRequired === OfonoSimManager.NoPin)
            return;

        simPinWindow.show();
    }

    OfonoManager {
        id: modemManager

        onModemsChanged: simPinWindow._updatePinModem()
    }

    Instantiator {
        id: simWatchers

        model: modemManager.modems

        /*
         * Asked on creation as well as on every change.
         *
         * The two handlers below only fire when something moves, and nothing
         * has to: a modem whose properties ofono had already settled before
         * this window was built arrives valid and locked, with no change to
         * report. Then no slot is ever scanned, _pinModemPath stays empty, and
         * the prompt points at the default modem -- which is exactly the case
         * this Instantiator exists to catch, a locked second SIM behind an
         * unlocked first one.
         */
        onObjectAdded: simPinWindow._updatePinModem()

        delegate: OfonoSimManager {
            modemPath: modelData

            onValidChanged: simPinWindow._updatePinModem()
            onPinRequiredChanged: simPinWindow._updatePinModem()
        }
    }

    OfonoSimManager {
        id: simManager
        objectName: "simPinManager"

        modemPath: _pinModemPath !== "" ? _pinModemPath : modemManager.defaultModem

        onEnterPinComplete: (error, errorString) => _handlePinComplete(error, errorString)
        onResetPinComplete: (error, errorString) => _handlePinComplete(error, errorString)

        // Read as the property: QOfono passes the map as the signal's argument,
        // and a handler that uses it without declaring it relies on parameter
        // injection, which Qt 6 deprecates.
        onPinRetriesChanged: {
            var retries = simManager.pinRetries || {};
            for (var type in retries) {
                if (type === PinTypes.SimPuk.toString() && retries[type] === 0)
                    _handleSimPermBlocked();
            }
        }

        onPinRequiredChanged: {
            // Whatever half-finished PUK sequence was in flight no longer
            // applies once the SIM asks for something else.
            _enteredPuk = "";
            pinInput.resetEntry();

            _maybeShow();
        }
    }

    SimPinInput {
        id: pinInput

        appTheme: simPinWindow.appTheme

        anchors.fill: parent
        visible: !emergencyDialer.visible

        simManager: simManager
        requestedPinType: simManager.pinRequired
        statusMessage: simPinWindow._statusMessage

        simSlot: simPinWindow._simSlot
        simCount: modemManager.modems.length
        operatorName: simPinWindow._simOperator

        onPinEntered: {
            _confirmedPinType = simManager.pinRequired
            simPinWindow._statusMessage = "";

            if (simManager.isPukType(simManager.pinRequired)) {
                if (_enteredPuk.length === 0) {
                    // First half of the PUK sequence: remember the PUK, then
                    // ask for the new PIN the SIM will be reset to.
                    _enteredPuk = pinInput.pin;
                    pinInput.requestNewPin();
                }
                else {
                    simManager.resetPin(simManager.pinRequired, _enteredPuk, pinInput.pin);
                }
            }
            else {
                simManager.enterPin(simManager.pinRequired, pinInput.pin);
            }
        }

        onEmergencyCallRequested: emergencyDialer.visible = true

        onCanceled: {
            simPinWindow.close();
        }
    }

    // A locked SIM must still be able to reach the emergency services; the
    // legacy app had a whole phoneEmergency card for exactly this.
    EmergencyDialerPage {
        id: emergencyDialer

        anchors.fill: parent
        visible: false

        appTheme: simPinWindow.appTheme
        telephonyManager: simPinWindow.telephonyManager
        voiceCallMgrWrapper: simPinWindow.voiceCallMgrWrapper

        onClosed: emergencyDialer.visible = false
    }
}
