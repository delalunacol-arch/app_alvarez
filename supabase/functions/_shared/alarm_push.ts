/** Payload for a trusted server sending FCM HTTP v1 after verifying a due delivery.
 * Use one current device token per recipient. No receipt or ledger fields enter the payload.
 */
export function alarmPush(token: string, alarm: {id:string;family_id:string;urgency:string}) {
  return { message: { token, data:{alarm_id:alarm.id,family_id:alarm.family_id,route:"alarmas"},
    notification:{title:"Alarma de Raíces",body:"Abre la aplicación para responder."},
    android:{priority:"HIGH",notification:{channel_id:"raices_alarmas_urgentes",sound:"alarm_urgent",tag:alarm.id}}
  }}
}
