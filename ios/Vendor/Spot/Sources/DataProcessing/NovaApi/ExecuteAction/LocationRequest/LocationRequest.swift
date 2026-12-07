//
//  LocationRequest.swift
//  Spot
//
//  Created by Leon Böttger on 07.12.24.
//

import Foundation
import Combine

class LocationRequest {
    let payload: Data

    init(canonicDeviceId: String, fcmRegistrationId: String, requestUUID: String, atAllAreas: Bool) {
        var actionRequest = NbeExecuteAction.create(canonicDeviceId: canonicDeviceId, gcmRegistrationId: fcmRegistrationId, requestUuid: requestUUID)

        // FindMy Ultra 1.10 (2026-12): Wie die Find-Hub-Web-App anfragen (batchexecute SWJ22b).
        // Seit ~2026-12-01 12:20 UTC liefert Google Netzwerk-Standorte (crowdsourced) nur noch,
        // wenn der Anfragende ein ANDROID_DEVICE ist. Als SPOT_DEVICE kam nur noch der eigene,
        // veraltete LAST_KNOWN-Bericht. locateTracker bleibt vorhanden, aber leer; scope.type
        // (der Tracker) bleibt SPOT_DEVICE. Vgl. leonboe1/GoogleFindMyTools #127 / PR #128.
        // `atAllAreas` wird dadurch nicht mehr gesendet (die Web-App kennt keinen Modus).
        _ = atAllAreas
        actionRequest.requestMetadata.type = .androidDevice
        actionRequest.action.locateTracker = ExecuteActionType.ExecuteActionLocateTrackerType()

        do {
            try payload = actionRequest.serializedData()
        } catch {
            payload = Data()
        }
    }
}
