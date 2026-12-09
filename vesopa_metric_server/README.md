# vesopa_metric_server (old location, not current)

**This folder is a leftover. The current Metric Membership server is
[`MetricMembership/server/`](../MetricMembership/server/).** Work there, not
here.

`vesopa_metric_server` was the first home of the Metric Membership server
(Node, Express, MySQL): the member API, the ANPR camera webhook and the staff
console for Metric Group at https://metric.vesopa.com. On 2026-09-27 commit
`bc6cb30f` moved it to `MetricMembership/server`. Git has tracked nothing
under `vesopa_metric_server/` since then.

What is left on disk is one compiled Python cache file and empty folders. The
name lives on: `MetricMembership/server/package.json` is still called
`vesopa_metric_server` (version 1.0.0 on 2026-12-08), and `/health` on the
live server answers `"app":"vesopa_metric"`.

- Current version: see `MetricMembership/server/package.json`. This folder
  has no version.
- Full description, structure, APIs, build, deploy and open tasks:
  [MetricMembership/README.md](../MetricMembership/README.md) and
  [MetricMembership/server/README.md](../MetricMembership/server/README.md).

## How it fits with the other Vesopa apps

It does not. Nothing runs, deploys from or refers to this folder. The live
server on the Cloud box (pm2 `metric.vesopa.com`, port 5085) is deployed by
`MetricMembership/server/scripts/deploy.py`.

## APIs and connections

None. This folder has no code. The current server serves `/api/v1`,
`/api/admin`, `/admin`, `/anpr/v1/gates/<key>/...`, `/auth/callback` and
`/health`, and connects to MySQL, auth.vesopa.com, the EPOS partner API and
the ANPR cameras; see
[MetricMembership/README.md](../MetricMembership/README.md#apis-and-connections).

## Structure (what is on disk, 2026-12-08)

```
vesopa_metric_server/
├── README.md                              this file (the only file not generated)
├── scripts/__pycache__/deploy.cpython-314.pyc   Python bytecode of the old deploy.py (2026-09-26, generated)
├── public/admin/, public/brand/           empty folders
├── schema/, src/adapters/, test/          empty folders
```

The folders are dated 2026-11-29, when the files were copied to the
Pontardawe PC.

## Build, run, test and deploy

Nothing here runs. Use `MetricMembership/server` (see its
[README](../MetricMembership/server/README.md)).

## Status

- 2026-09-27: last commits here were the nginx include and pinned port
  (`25449660`), the org admin scripts (`1de65968`) and the shared request log
  (`89148005`); then moved to `MetricMembership/server`. Superseded.
- Comparison done 2026-12-08: `git ls-files vesopa_metric_server` lists no
  files; all later server work (EPOS link 2026-10-04, Store test login,
  privacy redirect, dependency bump 2026-11-24) is in
  `MetricMembership/server`.

## What's left

- [ ] Owner to decide whether to delete this leftover folder. Nothing in it is needed (one generated cache file). Source: README review, 2026-12-08. Waits on: owner.

All open tasks for the server itself are in
[MetricMembership/README.md](../MetricMembership/README.md#whats-left).
