/*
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

import LuneOS.Service 1.0

import "../model"
import "IncomingCallsService.js" as IncomingCallsService
import "CallMessages.js" as CallMessages
import "PhoneNumberUtils.js" as PhoneNumberUtils

/**
 * Missed-call, call-ended and voicemail notifications.
 *
 * The legacy app posted these onto the webOS dashboard from
 * phonePopups/sources/MissedCall.js; on LuneOS the equivalent is a toast from
 * com.webos.notification. Tapping the toast relaunches the phone app on the
 * call log.
 *
 * A missed call first comes up as MissedCallAlert, as 2.2.4's popup did, and
 * only goes to the notifications when that alert is minimized without being
 * answered (postMissedCall) - with the red missed call icon 2.2.4's dashboard
 * showed, notification-large-missed.png.
 *
 * Their sounds are legacy's too, both of the notifications class: a voicemail
 * in its banner, a missed call as its alert comes up, and not again when it
 * is minimized.
 */
Item {
    id: notificationManager

    property VoiceCallMgrWrapper voiceCallManager
    property TelephonyManager telephonyManager
    property ContactsModel contacts
    property CallAlertSounds alertSounds
    /// The call services (CallTransports), for the icon of the service a call
    /// went over. Without it every banner carries the Phone app's icon.
    property var callTransports: null

    readonly property string appId: "org.webosports.app.phone"

    /*
     * The way back to a call from another app. 2.2.4 had none: a call that
     * was going on while another card was in front could be found only by
     * its card. A Teams meeting is left for Messaging or Email many times
     * over, so while a call is going on and its screen is not what the user
     * is looking at, the notification area has an entry for it, under the
     * icon of the service it goes over: the call's name and "Tap to return
     * to call". A tap brings the call screen forward (the launch action
     * "activecall"). The entry goes when the call ends or its screen is
     * back in front.
     *
     * main.qml says when: `callAway`, and `awayCall`, the call it is about.
     * The entry is posted only once the screen has been away for
     * returnToCallDelayMs, as it is away for a moment whenever the call
     * screen changes between its voice and its video page.
     */
    property bool callAway: false
    property var awayCall: null
    property int returnToCallDelayMs: 1500

    /// The entry's id once the notification service has given it; "" before.
    property string _returnToastId: ""
    /// The entry was asked for and its id is still on its way.
    property bool _returnPosting: false

    onCallAwayChanged: {
        if (callAway) {
            returnDelay.restart();
        } else {
            returnDelay.stop();
            _closeReturnToCall();
        }
    }

    Timer {
        id: returnDelay
        interval: notificationManager.returnToCallDelayMs
        onTriggered: notificationManager._postReturnToCall()
    }

    function _postReturnToCall() {
        if (!callAway || _returnPosting || _returnToastId.length > 0)
            return;
        var call = awayCall;
        var name = call ? _callNameFor(call) : "";
        var overrides = { title: name.length > 0 ? name : CallMessages.callInProgress };
        var icon = call ? _serviceIconFor(call) : "";
        if (icon.length > 0)
            overrides.iconUrl = icon;
        _returnPosting = true;
        _createToast(CallMessages.returnToCall, { id: appId, params: { action: "activecall" } },
                     overrides, function(toastId) {
                         _returnPosting = false;
                         _returnToastId = toastId || "";
                         // the call ended, or its screen came back, meanwhile
                         if (!callAway)
                             _closeReturnToCall();
                     });
    }

    function _closeReturnToCall() {
        if (_returnToastId.length === 0)
            return;
        var id = _returnToastId;
        _returnToastId = "";
        _closeToast(id);
    }

    function _closeToast(toastId) {
        lunaService.call("luna://com.webos.notification/closeToast",
                         JSON.stringify({ toastId: toastId }), undefined,
                         function(error) { console.log("Could not close notification: " + error); });
    }

    /// What a call is called in a banner: the contact's name, else the name
    /// the call itself carries (a meeting's title), else its number as it is
    /// shown; "" when there is not even a number.
    function _callNameFor(call) {
        var lineId = String(call.lineId || "");
        var name = _displayNameFor(lineId);
        // A meeting's line id is its thread id, which says nothing to the user.
        if (name.length === 0)
            name = String(call.displayName || "");
        if (name.length === 0 && lineId.length > 0)
            name = PhoneNumberUtils.formatForDisplay(lineId,
                                                     contacts ? contacts.countryCode : "US", false);
        return name;
    }

    /// The icon of the messaging service a call goes over, from its account
    /// template; "" for a cellular call, which keeps the Phone app's.
    function _serviceIconFor(call) {
        var transport = callTransports && call.providerId
                ? callTransports.transportFor(call.providerId) : null;
        return transport ? String(transport.bannerIcon || transport.icon || "") : "";
    }

    /// Emitted alongside the toast so the app can also raise its own alert
    /// window while the screen is off.
    signal missedCall(string lineId, string displayName);

    function notifyMissedCall(lineId, displayName) {
        var name = (displayName && displayName.length > 0) ? displayName : lineId;

        if (alertSounds)
            alertSounds.playNotification();

        missedCall(lineId, name);
    }

    /// The missed call alert was minimized: the call goes to the notifications.
    /// Answers the toast posted.
    function postMissedCall(lineId, displayName, missedAt) {
        var name = (displayName && displayName.length > 0) ? displayName : lineId;
        var when = Qt.formatTime(missedAt, Qt.locale().timeFormat(Locale.ShortFormat));

        return _createToast(qsTr("%1 at %2").arg(name).arg(when),
                     { id: appId, params: { action: "calllog" } },
                     { title: CallMessages.missedCallTitle,
                       iconUrl: "/usr/palm/applications/" + appId
                                + "/qml/views/images/phone/notification-large-missed.png" });
    }

    /*
     * A call ended the ordinary way while the call screen was not in front:
     * 2.2.4's announceDisconnectNormal banner. "Call with <name> ended", the
     * name being the contact's or, without one, the call's own name or, without
     * that, the number as it is shown;
     * "Call ended" when there is not even a number; "Conference call ended"
     * once for a conference, whose calls end one after the other. No sound,
     * as legacy's banner had none. Answers the payload posted, if any.
     */
    property real _conferenceEndedAt: 0
    readonly property int _conferenceEndWindowMs: 3000

    function notifyCallEnded(call) {
        if (!call)
            return undefined;

        var message;
        if (call.isMultiparty) {
            var now = Date.now();
            if (now - _conferenceEndedAt < _conferenceEndWindowMs)
                return undefined;
            _conferenceEndedAt = now;
            message = CallMessages.conferenceCallEnded;
        } else {
            var name = _callNameFor(call);
            message = name.length > 0 ? CallMessages.callEndedWith.arg(name)
                                      : CallMessages.callEndedNoName;
        }

        // A call over a messaging service is announced under that service's
        // icon, as its messages are; a cellular call under the Phone app's.
        var icon = _serviceIconFor(call);
        return _createToast(message, { id: appId, params: {} },
                            icon.length > 0 ? { iconUrl: icon } : undefined);
    }

    /// `silent`: the count did not bring anything new. Answers the payload
    /// posted, if any.
    function notifyVoicemail(count, silent) {
        if (count <= 0)
            return undefined;

        return _createToast(count === 1 ? qsTr("1 new voicemail message")
                                        : qsTr("%1 new voicemail messages").arg(count),
                            { id: appId, params: { action: "voicemail" } },
                            silent ? undefined : { soundClass: "notifications" });
    }

    /*
     * As legacy's VoicemailService: no sound for the first count after a
     * start, or for one that went down, which is the user having heard a
     * message. -1 until the SIM's count is known.
     */
    property int _voicemailCount: -1

    function _voicemailCountUpdated(count, known) {
        var isNew = _voicemailCount >= 0 && count > _voicemailCount;
        if (known)
            _voicemailCount = count;
        return notifyVoicemail(count, !isNew);
    }

    /// `overrides` adds to or replaces fields of the payload: a title, or an
    /// icon of the notification's own. `posted`, if given, is called with the
    /// id the notification service gave the entry. Answers the payload posted.
    function _createToast(message, launchParams, overrides, posted) {
        var payload = {
            sourceId: appId,
            message: message,
            iconUrl: "/usr/palm/applications/" + appId + "/icon.png",
            onclick: { appId: launchParams.id, params: launchParams.params }
        };
        for (var key in (overrides || {}))
            payload[key] = overrides[key];

        lunaService.call("luna://com.webos.notification/createToast", JSON.stringify(payload),
                         posted ? function(message) {
                             var reply = JSON.parse(message.payload);
                             posted(reply.returnValue === true ? String(reply.toastId || "") : "");
                         } : undefined,
                         function(error) {
                             console.log("Could not post notification: " + error);
                             if (posted)
                                 posted("");
                         });
        return payload;
    }

    function _displayNameFor(lineId) {
        if (!contacts) return "";

        var match = contacts.personByPhoneNumber(lineId);
        if (!match || !match.foundPerson) return "";

        var person = match.foundPerson;
        return (person.nickname && person.nickname.length > 0)
                    ? person.nickname
                    : (person.name.givenName + " " + person.name.familyName).trim();
    }

    Connections {
        target: notificationManager.voiceCallManager

        function onEndingCall(voiceCall) {
            // Only calls that rang out unanswered count as missed; the user
            // rejecting a call is "ignored" and is not worth a notification.
            if (!voiceCall.isIncoming)
                return;
            if (IncomingCallsService.getActionForCall(voiceCall.handlerId) !== IncomingCallsService.Missed)
                return;

            notifyMissedCall(voiceCall.lineId, _displayNameFor(voiceCall.lineId));
        }
    }

    Connections {
        target: notificationManager.telephonyManager

        function onVoicemailMessageCountChanged() {
            notificationManager._voicemailCountUpdated(telephonyManager.voicemailMessageCount,
                                                       telephonyManager.voicemailCountKnown);
        }

        function onVoicemailCountKnownChanged() {
            if (telephonyManager.voicemailCountKnown)
                notificationManager._voicemailCount = telephonyManager.voicemailMessageCount;
        }
    }

    LunaService {
        id: lunaService
        name: "org.webosports.app.phone"
    }
}
