# Third-party software: snapscheduler

The `SnapshotSchedule` objects this chart renders are read and run by **snapscheduler**
(<https://github.com/backube/snapscheduler>), which the module `cluster-addons/rwx-storage`
installs as a separate Helm release.

- Licence: GNU Affero General Public Licence version 3 or later (AGPL-3.0-or-later).
  Full text: <https://github.com/backube/snapscheduler/blob/v3.5.0/LICENSE>
- Source code of the version installed by default (3.5.0): <https://github.com/backube/snapscheduler/tree/v3.5.0>
- It is used unmodified. By default the chart (`https://backube.github.io/helm-charts/`, `snapscheduler` 3.5.0) and
  its images (`quay.io/backube/snapscheduler`, `quay.io/brancz/kube-rbac-proxy`) are the upstream ones.
  A deployment that points the module at its own registry must copy them unchanged, and keep this
  notice and the source link with the copy.
- Nothing in this repository is a copy or a derivative of it: this chart only holds Xema's own
  `VolumeSnapshotClass` and `SnapshotSchedule` objects, which are data for the operator.
