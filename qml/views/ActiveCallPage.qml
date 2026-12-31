/*
 * Copyright (C) 2014 Roshan Gunasekara <roshan@mobileteck.com>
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

import QtQuick 2.15
import QtQuick.Layouts 1.0

import org.nemomobile.voicecall 1.0

import LuneOS.System 1.0
import LuneOS.Telephony 1.0

import LunaNext.Common 0.1
import LuneOS.Components 1.0

import "../services"
import "../services/PhoneNumberUtils.js" as PhoneNumberUtils
import "../services/CallMessages.js" as CallMessages
import "../services/CallLines.js" as CallLines

/**
 * The in-call screen.
 *
 * Laid out like the webOS 3.x call card: a single centred panel holding one
 * line per call, and a row of controls underneath. A second call stacks into
 * the same card rather than replacing it, which is what makes swapping and
 * merging make sense visually.
 *
 * Beyond the single call the original QML app handled, this covers what the
 * legacy ActiveCall/MultilineCall scenes did -- hold, swap, conference, split,
 * audio routing, post-dial DTMF -- and shows which Synergy account each call is
 * on.
 */
BasePage {
    id: root

    pageName: "ActiveCall"

    property Item dtmfKeypadDialog
    property var voiceCallManager: voiceCallMgrWrapper ? voiceCallMgrWrapper.manager : null

    /// Emitted when the user taps "Add call" and wants the dialpad back.
    signal addCallRequested();

    /**
     * The call screen over the lock screen. Legacy's PIN card held the same
     * ActiveCall in lockedmode: everything a call needs, but "Add Call" -
     * which would open the dialpad and the rest of the phone - becomes
     * "Unlock", which goes to the lock screen to be unlocked first.
     */
    property bool lockedMode: false
    /// Emitted when the user taps "Unlock" in lockedMode.
    signal unlockRequested();

    /// A call is being talked on, so speaker, mute and the dialpad mean
    /// something. Any call, not just the page's own: with a call on hold the
    /// page can be showing that one.
    property bool voiceCallIsActive: voiceCallMgrWrapper ? voiceCallMgrWrapper.hasActiveCall
                                                         : (!!voiceCall && voiceCall.status === VoiceCall.STATUS_ACTIVE)

    // Every call in progress, in lines as webOS 2.x had them: a call on its
    // own is a line, the whole conference is one. One line fills the card;
    // with more, each stacks in it with its own hangup (MultiLineView).
    readonly property var allCalls: voiceCallMgrWrapper ? voiceCallMgrWrapper.allCallsList : []
    readonly property var _liveLines: CallLines.group(allCalls)
    readonly property var lines: ended ? _endedLines : _liveLines

    /**
     * The last call has ended and the screen stays a moment to say so, as
     * 2.2.4's did (ActiveCall.DISCONNECTED_WAIT, LineState's "Ended"):
     * PhoneWindow sets this and takes the page down a second later. The card
     * keeps showing the call it was showing, the time reads "Ended" and the
     * controls take no taps. By then the call is out of the list, so what it
     * showed is what it last had.
     */
    property bool ended: false
    property var _endedLines: []
    property string _endedAddress: ""
    property string _endedCallName: ""

    on_LiveLinesChanged: {
        if (_liveLines.length > 0 && !ended)
            _endedLines = _liveLines;
    }
    onFormattedAddressChanged: {
        if (formattedAddress.length > 0 && !ended)
            _endedAddress = formattedAddress;
    }
    // The call is out of the list, and its name gone, before the page says
    // "Ended": only a name is kept, as with the address.
    onCallNameChanged: {
        if (callName.length > 0 && !ended)
            _endedCallName = callName;
    }
    readonly property bool multipleLines: lines.length > 1
    /// A conference and nothing else: 2.x's SingleConferenceCall, the card
    /// titled "Conference call" over the list of who is in it.
    readonly property bool conferenceOnly: lines.length === 1 && lines[0].conference

    // Which call the controls apply to. Follows the active call unless the user
    // taps another line.
    property var selectedCall: voiceCall

    onVoiceCallChanged: {
        // another call: the name kept for the last one is not its name
        if (voiceCall && voiceCall !== selectedCall)
            _endedCallName = "";
        selectedCall = voiceCall;
        // Pointed at a call again: it is not the one that ended.
        if (voiceCall)
            ended = false;
    }

    readonly property alias keyTone: keyTonePlayer

    KeyTonePlayer { id: keyTonePlayer }

    /*
     * The call the controls act on is gone: it ended, and the page was not
     * told which call to show next (PhoneWindow does tell it, but not, say,
     * over the lock screen). Move to the call that is left - the held one,
     * if that is all there is, so the card shows it and Resume takes it back
     * - rather than go on showing a call that has ended.
     */
    function _followRemainingCall() {
        if (!voiceCallMgrWrapper)
            return;
        var current = root.selectedCall;
        if (current && root.allCalls.indexOf(current) >= 0 &&
            current.status !== VoiceCall.STATUS_DISCONNECTED &&
            current.status !== VoiceCall.STATUS_NULL)
            return;
        var next = voiceCallMgrWrapper.callAfterEnding(current ? current.handlerId : "");
        if (next)
            root.selectedCall = next;
    }

    Connections {
        target: root.voiceCallMgrWrapper
        ignoreUnknownSignals: true
        function onCallsRevisionChanged() { root._followRemainingCall(); }
        function onCallControlPendingChanged() {
            if (!root.voiceCallMgrWrapper.callControlPending)
                tapGuardTime.restart();
        }
    }

    /*
     * The card changes shape when a merge or a split lands, a second or so
     * after the tap, and a second tap on a control that seemed to do nothing
     * lands on whatever came to be there. So the spot that was tapped takes no
     * taps until the change has settled. It is that spot and no more, and
     * Split, which has just come up, waits the same time. For End see
     * _linesBottom.
     */
    property int tapGuardMs: 1500

    function _guardTapSpot(button) {
        var spot = button.mapToItem(root, 0, 0);
        tapGuard.x = spot.x;
        tapGuard.y = spot.y;
        tapGuard.width = button.width;
        tapGuard.height = button.height;
        tapGuardTime.restart();
    }

    Timer {
        id: tapGuardTime
        interval: root.tapGuardMs
    }

    /*
     * Where the card ended with several lines. A conference alone is a much
     * shorter card, and centred it brought End up over where the lower merge
     * arrow had been, for as long as the conference lasted: a tap there nearly
     * three seconds after a merge ended both calls. So it keeps that bottom
     * edge, End and the controls staying where they were, and the arrow's spot
     * is the call's time. A conference with no lines before it is centred.
     */
    property real _linesBottom: -1

    readonly property string formattedAddress: selectedCall
        ? PhoneNumberUtils.formatForDisplay(selectedCall.lineId,
                                            contacts ? contacts.countryCode : "US", false)
        : ""
    /// The name the call itself carries: what a connector says the far side is
    /// called. For a call that no contact matches this is all there is to show
    /// but the address, and a meeting's address is an id nobody can read.
    readonly property string callName: selectedCall && selectedCall.displayName
        ? String(selectedCall.displayName).trim() : ""
    /// callName, kept through the moment the page says "Ended".
    readonly property string shownCallName: ended ? _endedCallName : callName

    /// formattedAddress, kept through the moment the page says "Ended".
    readonly property string shownAddress: ended ? _endedAddress : formattedAddress

    /// The modem is registered with IMS for voice; see TelephonyManager.imsVoice.
    readonly property bool imsVoice: !!telephonyManager && telephonyManager.imsVoice
    /// That IMS goes over Wi-Fi; see TelephonyManager.imsWifi.
    readonly property bool imsWifi: !!telephonyManager && telephonyManager.imsWifi === true

    /**
     * The network a Synergy call is going over, in caps. For a cellular call
     * "VoLTE" when it goes over IMS ("VoWiFi" over Wi-Fi) and blank otherwise. Blank for a provider
     * the transport registry does not know -- otherwise an unrecognised id
     * gets tidied into a label and shown as if it were the name of a service.
     */
    readonly property string serviceLabel: {
        if (!selectedCall || !callTransports) return "";
        var bearer = callTransports.callBearerLabel(selectedCall, imsVoice, imsWifi);
        if (bearer.length > 0) return bearer;

        var provider = selectedCall.providerId || "";
        if (provider.length === 0 || provider === callTransports.cellularTransport) return "";
        if (!callTransports.transportFor(provider)) return "";

        return callTransports.labelFor(provider).toUpperCase();
    }

    /**
     * The grey line under the number: "Conference call" when the other end
     * made this call part of a conference it hosts (ours is shown as
     * conferenceOnly instead), then the network it goes over.
     */
    readonly property string detailLabel: {
        var parts = [];
        if (selectedCall && selectedCall.isRemoteMultiparty === true
                && !selectedCall.isMultiparty)
            parts.push(CallMessages.conferenceCall);
        if (serviceLabel.length > 0)
            parts.push(serviceLabel);
        return parts.join(" \u00b7 ");
    }

    /**
     * The header's "change to video" button, as 2.2.4's GlassCallHeader:
     * shown for a single messaging call whose account declares a video format
     * (SingleLineSingleCall.videoSupported), not once the call shows video.
     * It is enabled once the call is up and greys out after the tap.
     */
    readonly property bool videoSwitchShown: !!selectedCall && !multipleLines && !conferenceOnly
        && typeof selectedCall.switchToVideo === "function"
        && !!callTransports && callTransports.supportsVideo(selectedCall.providerId || "")
        && selectedCall.showsVideo !== true
    readonly property bool videoSwitchEnabled: videoSwitchShown
        && selectedCall.status === VoiceCall.STATUS_ACTIVE
        && selectedCall.videoSwitchRequested !== true

    function open() { root.visible = true }
    function close() { root.visible = false }

    // The page behind the call: #25394a with backdrop-phone.png banded across
    // the top of it, which is what .single-call-simple is.
    color: '#25394a'
    gradient: null

    Image {
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: sourceSize.height
        source: appTheme.image("backdrop-phone.png")
        fillMode: Image.TileHorizontally
    }

    /**
     * Height left for the photo once the rest of the card and the controls
     * below it have theirs: the page's height less the gap above the card,
     * the card's other rows and the controls. Summed from the rows rather
     * than taken from the card, whose height includes the photo itself.
     * The original was laid out for a 320x480 portrait screen; a square one
     * such as the Zinwa Q25's has nothing like the height for all of it.
     */
    readonly property real _photoRoom: height - Units.gu(2)
                                       - nameSlot.height - flipable.height - postDialSlot.height
                                       - durationSlot.height - hangupSlot.height
                                       - Units.gu(1.5) - controlsRow.height - Units.gu(1)

    /**
     * The call card
     **/

    Item {
        id: card
        objectName: "callCard"

        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.max(Units.gu(2), root.conferenceOnly && root._linesBottom >= 0
                                     ? root._linesBottom - height
                                     : (parent.height - controlsRow.height - Units.gu(4) - height) / 2)

        width: Math.min(parent.width - Units.gu(4), Units.gu(40))
        height: cardColumn.height

        function _noteBottom() {
            if (root.multipleLines)
                root._linesBottom = y + height;
        }
        onYChanged: _noteBottom()
        onHeightChanged: _noteBottom()

        /*
         * The glass the call sits behind. One nine-slice covers what the
         * original splits between .single-call-header, .single-call-glass and
         * .glass-footer: the top sixty-one rows are the header, the bottom
         * twenty-two the footer, and the translucent black between them
         * stretches to however tall the card is.
         */
        BorderImage {
            anchors.fill: parent
            source: appTheme.image("glass-panel.png")
            border { left: 22; right: 22; top: 61; bottom: 22 }
            horizontalTileMode: BorderImage.Stretch
            verticalTileMode: BorderImage.Stretch
        }

        Column {
            id: cardColumn
            width: parent.width

            // Who is on the line. Eighteen pixel name over a sixteen pixel
            // address over a fourteen pixel network label, all centred, as
            // .single-call-display-name / -address / -label have them.
            Item {
                id: nameSlot
                width: parent.width
                height: visible ? nameColumn.height + Units.gu(1.6) : 0
                visible: !root.multipleLines

                // The legacy button: shared/images/voice_to_video.png, a
                // 70x154 sprite with the normal state at y 8 and the pressed
                // and disabled state at y 81, 68 pixels square, at the left
                // of the header (glasscallheader.css, activecall.css).
                Item {
                    id: videoSwitchButton
                    objectName: "videoSwitchButton"

                    readonly property bool lit: !root.videoSwitchEnabled || videoSwitchArea.pressed

                    anchors {
                        left: parent.left
                        leftMargin: Units.gu(0.6)
                        verticalCenter: nameColumn.verticalCenter
                    }
                    width: Units.gu(6.8)
                    height: Units.gu(6.8)
                    clip: true
                    visible: root.videoSwitchShown

                    Image {
                        x: 0
                        y: videoSwitchButton.lit ? -Units.gu(8.1) : -Units.gu(0.8)
                        width: Units.gu(7.0)
                        height: Units.gu(15.4)
                        source: root.appTheme.image("voice_to_video.png")
                        smooth: true
                    }

                    MouseArea {
                        id: videoSwitchArea
                        objectName: "videoSwitchArea"
                        anchors.fill: parent
                        enabled: root.videoSwitchEnabled
                        onClicked: root.selectedCall.switchToVideo()
                    }
                }

                Column {
                    id: nameColumn

                    // Room for the button on both sides keeps the name centred.
                    readonly property real sideMargin: root.videoSwitchShown
                        ? videoSwitchButton.width + Units.gu(0.8) : Units.gu(1.2)

                    anchors {
                        top: parent.top
                        topMargin: Units.gu(0.8)
                        left: parent.left
                        right: parent.right
                        leftMargin: sideMargin
                        rightMargin: sideMargin
                    }
                    spacing: 0

                    Text {
                        id: displayName

                        // The name if the caller is known, else the name the
                        // call carries, else what they dialled from. A Contact
                        // that has not resolved yet reports no name rather than
                        // an empty one.
                        readonly property string contactName:
                            root.currentContact ? String(root.currentContact.displayLabel || "").trim() : ""

                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        color: '#ffffff'
                        font.pixelSize: Units.gu(1.8)
                        lineHeight: Units.gu(3.6)
                        lineHeightMode: Text.FixedHeight
                        text: root.conferenceOnly ? CallMessages.conferenceCall
                            : contactName.length > 0 ? contactName
                            : root.shownCallName.length > 0 ? root.shownCallName : root.shownAddress
                    }

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        color: '#ffffff'
                        font.pixelSize: Units.gu(1.6)
                        visible: !root.conferenceOnly && displayName.contactName.length > 0 && text.length > 0
                        text: root.shownAddress
                    }

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        color: '#999999'
                        font.pixelSize: Units.gu(1.4)
                        objectName: "callDetail"
                        visible: !root.conferenceOnly && text.length > 0
                        text: root.detailLabel
                    }
                }
            }

            // One line per line of calls - a call, or the whole conference.
            // The photo only appears for a single call -- with two lines up
            // there is no room, exactly as on the original.
            Repeater {
                model: root.lines

                delegate: Column {
                    required property var modelData
                    required property int index

                    width: cardColumn.width

                    // Hairline between stacked lines.
                    Rectangle {
                        width: parent.width
                        height: index > 0 ? 1 : 0
                        color: '#00000060'
                    }

                    CallLineDelegate {
                        id: callLine

                        objectName: "callLine" + index
                        width: cardColumn.width

                        voiceCall: modelData.call
                        conference: modelData.conference
                        lineDuration: CallLines.duration(modelData)
                        contacts: root.contacts
                        appTheme: root.appTheme
                        callTransports: root.callTransports
                        imsVoice: root.imsVoice
                        imsWifi: root.imsWifi
                        selected: root.multipleLines && CallLines.lineOf(root.lines, root.selectedCall) === modelData
                        showFooter: root.multipleLines
                        canJoin: root.multipleLines && voiceCallMgrWrapper.canMerge
                        joinPending: !!voiceCallMgrWrapper.callControlPending
                        visible: root.multipleLines

                        onClicked: root.selectedCall = modelData.call
                        // The conference's hangup ends the conference.
                        onHangupRequested: voiceCallMgrWrapper.hangupCalls(modelData.calls)
                        onJoinRequested: {
                            root._guardTapSpot(callLine.joinButton);
                            voiceCallMgrWrapper.merge();
                        }
                        onAddContactRequested: root._addToContacts(modelData.call.lineId)
                    }
                }
            }

            // The contact's photo in its stamp frame, shown for a single call.
            // It is the one thing on the card that can give way: on a short
            // screen it shrinks, and goes, before the controls below the card
            // are pushed off the bottom.
            Item {
                id: photoSlot
                width: parent.width
                height: visible ? Math.min(Units.gu(16.6), root._photoRoom) : 0
                visible: !root.multipleLines && !root.conferenceOnly && !flipable.flipped && root._photoRoom >= Units.gu(7)

                Item {
                    anchors.centerIn: parent
                    height: Math.min(Units.gu(14), parent.height - Units.gu(2.6))
                    width: Math.round(height * 17 / 14)

                    Image {
                        id: imageAvatar
                        anchors.fill: parent

                        asynchronous: true
                        fillMode: Image.PreserveAspectCrop
                        smooth: true
                        source: root.currentContact ? root.currentContact.avatarPath : appTheme.image("contacts-unknown-icon-large.png")
                    }

                    // active-photo-overlay.png is three pixels proud of the
                    // photo on every side, which is how it frames it.
                    Image {
                        anchors.centerIn: parent
                        width: parent.width + Units.gu(0.6)
                        height: parent.height + Units.gu(0.6)
                        source: appTheme.image("active-photo-overlay.png")
                    }
                }
            }

            // In place of the photo, who is in the conference, as 2.x's
            // SingleConferenceCall listed them. Tapping one opens a drawer to
            // hang up on them alone or take them aside into a private call.
            ConferenceMembers {
                id: conferenceSlot
                objectName: "conferenceMembers"
                width: parent.width
                visible: root.conferenceOnly && !flipable.flipped
                height: visible ? implicitHeight : 0

                calls: root.conferenceOnly ? root.lines[0].calls : []
                canPrivate: voiceCallMgrWrapper.canSplit
                contacts: root.contacts
                appTheme: root.appTheme

                onHangupRequested: (call) => call.hangup()
                onPrivateRequested: (call, button) => {
                    root._guardTapSpot(button);
                    voiceCallMgrWrapper.split(call);
                }
            }

            // The DTMF pad takes the photo's place when the dialpad is on.
            Item {
                id: flipable

                property bool flipped: false

                width: parent.width
                height: flipped ? Units.gu(26) : 0
                visible: flipped
                clip: true

                Rectangle {
                    anchors.fill: parent
                    color: '#00000080'
                }

                // The tones sent so far, and only those: the number is in the
                // header already. They start over with another call.
                Text {
                    id: tLineId
                    objectName: "dtmfDigits"
                    anchors { top: parent.top; horizontalCenter: parent.horizontalCenter }
                    height: Units.gu(3)
                    verticalAlignment: Text.AlignVCenter
                    color: '#ffffff'
                    font.pixelSize: Units.gu(1.6)
                    text: ""

                    Connections {
                        target: root
                        function onSelectedCallChanged() { tLineId.text = ""; }
                    }
                }

                NumPad {
                    objectName: "dtmfPad"
                    appTheme: root.appTheme
                    anchors {
                        top: tLineId.bottom
                        bottom: parent.bottom
                        right: parent.right
                        left: parent.left
                    }
                    mode: 'dtmf'

                    // Send the tone down the line as well as echoing it, which
                    // the original page never did -- the pad looked live but
                    // was not. The beep goes after it and waits for nothing,
                    // and not for a call on hold, which takes no tones
                    // (Android's CallsManager.playDtmfTone).
                    onSendKey: (keycode) => {
                        var tone = String.fromCharCode(keycode);
                        tLineId.text += tone;
                        if (root.selectedCall) {
                            root.selectedCall.sendDtmf(tone);
                            if (root.selectedCall.status !== VoiceCall.STATUS_HELD)
                                keyTonePlayer.play(tone, true);
                        }
                    }
                }
            }

            // A post-dial string that stopped at a 'wait' needs the user to say go.
            Item {
                id: postDialSlot
                width: parent.width
                height: visible ? Units.gu(5) : 0
                visible: postDialPrompt.remainder.length > 0

                Text {
                    id: postDialPrompt
                    property string remainder: ""

                    anchors.centerIn: parent
                    color: '#ffffff'
                    font.pixelSize: Units.gu(1.6)
                    text: qsTr("Send %1").arg(remainder)
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        voiceCallMgrWrapper.sendPendingPostDial(root.selectedCall);
                        postDialPrompt.remainder = "";
                    }
                }

                Connections {
                    target: voiceCallMgrWrapper
                    function onPostDialWaiting(voiceCall, remainder) {
                        postDialPrompt.remainder = remainder;
                    }
                }
            }

            // How long the call has been up, with MUTE called out in front of
            // it while the microphone is off -- LineState's prefix label.
            Item {
                id: durationSlot
                width: parent.width
                height: visible ? Units.gu(4.5) : 0
                // With several lines each carries its own time; a timer of the
                // card's own under them belonged to no line in particular.
                visible: !root.multipleLines

                Row {
                    anchors.centerIn: parent
                    spacing: Units.gu(0.5)

                    Text {
                        color: '#ffffff'
                        font.bold: true
                        font.pixelSize: Units.gu(1.6)
                        visible: voiceCallMgrWrapper ? voiceCallMgrWrapper.isMicrophoneMuted : false
                        text: qsTr("MUTE")
                    }

                    Text {
                        objectName: "callState"
                        color: '#ffffff'
                        font.pixelSize: Units.gu(1.6)
                        // "On hold" for a call left on hold on its own, as
                        // LineState labelled it; the time otherwise.
                        text: root.ended
                                  ? CallMessages.callStateEnded
                              : root.selectedCall && root.selectedCall.status === VoiceCall.STATUS_HELD
                                  ? CallMessages.callStateHold
                              // Held at the far end: the call is still active
                              // here, so it would otherwise just keep counting.
                              // Not our own conference, which times itself.
                              : !root.conferenceOnly
                                  && root.selectedCall && root.selectedCall.status === VoiceCall.STATUS_ACTIVE
                                  && root.selectedCall.isRemoteHeld === true
                                  ? CallMessages.callStateRemoteHold
                              : root.conferenceOnly
                                  ? PhoneNumberUtils.formatDuration(CallLines.duration(root.lines[0]))
                              : root.selectedCall
                                  ? PhoneNumberUtils.formatDuration(root.selectedCall.duration)
                                  : ""
                    }
                }
            }

            // With a single call this ends it; with several, each line carries
            // its own hangup and this ends them all.
            Item {
                id: hangupSlot
                width: parent.width
                height: Units.gu(6.6)

                // Three states stacked in the one file, in the order the CSS
                // slices them: up, disabled, down.
                SpriteIcon {
                    anchors {
                        left: parent.left
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                        leftMargin: Units.gu(0.6)
                        rightMargin: Units.gu(0.6)
                    }
                    height: Units.gu(6.6)

                    source: appTheme.image("disconnect-button.png")
                    frameCount: 3
                    frame: hangupAllArea.pressed ? 2 : 0
                }

                MouseArea {
                    id: hangupAllArea
                    objectName: "hangupArea"
                    anchors.fill: parent
                    onClicked: {
                        if (root.multipleLines || root.conferenceOnly)
                            voiceCallMgrWrapper.hangupInProgress();
                        else if (root.selectedCall)
                            root.selectedCall.hangup();

                        root.close();
                    }
                }
            }
        }
    }

    /**
     * The call controls
     **/

    Row {
        id: controlsRow

        anchors {
            top: card.bottom
            topMargin: Units.gu(1.5)
            horizontalCenter: parent.horizontalCenter
        }
        spacing: Units.gu(0.6)

        AudioRouteButton {
            appTheme: root.appTheme
            audioRouteManager: root.audioRouteManager
            visible: root.voiceCallIsActive
        }

        CallActionButton {
            appTheme: root.appTheme
            visible: root.voiceCallIsActive
            iconSource: appTheme.image("menu-icon-mute.png")
            label: qsTr("Mute")
            // Through the wrapper, which asks audiod: the nemo manager hands mute to
            // org.maemo.Playback.Manager, which nothing on LuneOS provides.
            active: voiceCallMgrWrapper ? voiceCallMgrWrapper.isMicrophoneMuted : false
            onClicked: voiceCallMgrWrapper.setMuteMicrophone(!voiceCallMgrWrapper.isMicrophoneMuted)
        }

        CallActionButton {
            appTheme: root.appTheme
            visible: root.voiceCallIsActive
            iconSource: appTheme.image("menu-icon-dtmfpad.png")
            label: qsTr("Dialpad")
            active: flipable.flipped
            onClicked: flipable.flipped = !flipable.flipped
        }

        // Swap and split only appear once there is something to act on, which
        // is how the legacy AbstractCallButtons decided too. Merge lives on the
        // call line itself, as it does on the original card.
        CallActionButton {
            objectName: "swapButton"
            appTheme: root.appTheme
            visible: voiceCallMgrWrapper.canSwap
            iconSource: appTheme.image("multicall-switch-button.png")
            label: qsTr("Swap")
            onClicked: voiceCallMgrWrapper.swap()
        }

        // The call left on hold when the other one ended: legacy's single
        // held line had Disconnect and Resume, Resume being its swap.
        CallActionButton {
            objectName: "resumeButton"
            appTheme: root.appTheme
            visible: root.voiceCallMgrWrapper.canResume
            iconSource: root.appTheme.image("multicall-resume-button.png")
            label: qsTr("Resume")
            onClicked: root.voiceCallMgrWrapper.resume()
        }

        CallActionButton {
            id: splitButton
            objectName: "splitButton"
            appTheme: root.appTheme
            visible: voiceCallMgrWrapper.canSplit
            actionEnabled: !tapGuard.enabled
            iconSource: appTheme.image("multicall-resume-button.png")
            label: qsTr("Split")
            onClicked: {
                root._guardTapSpot(splitButton);
                voiceCallMgrWrapper.split(root.selectedCall);
            }
        }

        CallActionButton {
            appTheme: root.appTheme
            visible: root.lockedMode || voiceCallMgrWrapper.canAddCall
            iconSource: appTheme.image(root.lockedMode ? "menu-icon-unlock.png" : "menu-icon-addcall.png")
            label: root.lockedMode ? qsTr("Unlock") : qsTr("Add Call")
            onClicked: root.lockedMode ? root.unlockRequested() : root.addCallRequested()
        }
    }

    // Over the card and the controls, wherever _guardTapSpot put it.
    MouseArea {
        id: tapGuard
        objectName: "tapGuard"
        z: 1
        enabled: tapGuardTime.running || !!root.voiceCallMgrWrapper.callControlPending
    }

    // The call has ended and the page is only saying so: nothing on it does
    // anything now (2.2.4 disabled the buttons of a line Disconnected).
    MouseArea {
        objectName: "endedGuard"
        anchors.fill: parent
        z: 2
        enabled: root.ended
        visible: root.ended
    }

    function _addToContacts(address) {
        // Contacts would open behind the lock screen, out of reach.
        if (root.lockedMode)
            return;
        launcher.launch("com.palm.app.contacts",
                        { launchType: "newContact", contact: { phoneNumbers: [ { value: address } ] } }, undefined,
                        function(error) { console.log("Could not open Contacts: " + error); });
    }

    AppLauncher {

        id: launcher

        clientName: "org.webosports.app.phone"

    }
}
