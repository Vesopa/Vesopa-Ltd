/**
 * What a Vesopa Go device is called where a person reads it.
 *
 * Until 2026-12-25 an iPad named itself "iPhone (Vesopa Go) 0B63", and its
 * sales, open bills, voids, site and given name are stored under that name.
 * The stored name stays, so none of them is split in two; here it is only read
 * as "iPad (Vesopa Go) 0B63", for the devices that reported themselves as an
 * iPad (epos_go_devices). For showing only: never join, filter or save by it.
 */
'use strict';

const WAS = 'iPhone (';

/** From rows of epos_go_devices (device_id, name, platform, form). */
function namesFrom(rows) {
  const byId = new Map((rows || []).filter((d) => d.name).map((d) => [String(d.device_id), d.name]));
  const ipads = (rows || [])
    .filter((d) => d.platform === 'ios' && d.form === 'tablet' && String(d.name || '').startsWith(WAS))
    .map((d) => d.name);
  return {
    /** A stored name as people read it, with whatever follows it ("... reader"). */
    of(name) {
      const text = String(name || '');
      return ipads.some((n) => text === n || text.startsWith(`${n} `)) ? `iPad${text.slice('iPhone'.length)}` : name;
    },
    /** The stored name a device last reported, by its id as Terminals has it. */
    stored: (deviceId) => (deviceId && (byId.get(`go-${deviceId}`) || byId.get(String(deviceId)))) || null,
  };
}

/** A venue's. Never throws: a list is not worth failing over a name. */
async function goDeviceNames(db, office) {
  try {
    const [rows] = await db.query('SELECT device_id, name, platform, form FROM epos_go_devices WHERE office = ?', [office]);
    return namesFrom(rows);
  } catch {
    return namesFrom([]);
  }
}

module.exports = { goDeviceNames, namesFrom };
