oxo-flow-methylseq
Copyright (c) 2026 oxo-flow-community

This pipeline is a port of nf-core/methylseq
(https://github.com/nf-core/methylseq), version 5.0.0, authored by
The nf-core/methylseq team.

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.

---------------------------------------------------------------------
Upstream license

This port is derived from nf-core/methylseq under the MIT license.
The upstream LICENSE is included verbatim in this repository at
LICENSE.upstream (fetched from the upstream repository at the ported
commit 46c8b0a474ec379d4bd6b20d7f496c7d32455cc5, tag 5.0.0).
(Apache-2.0 §4(d): attribution notices from the Source form must be
retained.)

bin/widen_targets_cpg.sh, bin/methylation_summary.sh and
bin/methylsieve_summary.sh are vendored verbatim from nf-core/methylseq
5.0.0 (MIT) so the 5.0.0 targeted filters, the rastair 2/general
methylation summaries and the methylsieve MultiQC content stay
byte-identical to upstream.

The port also pins these upstream tools; their conda packages are
installed, not vendored: riker 0.5.0, methurator 2.2.0,
methylsieve 0.3.0 and fgumi 0.9.0 are MIT-licensed bioconda packages
(per their bioconda metadata). No code from them is copied into this
repository.

rastair version 2 (used behind the accept_rastair2_license gate) is free
for non-commercial research use only. Commercial use requires a license
from Oxford University Innovation (enquiries@innovation.ox.ac.uk, reference
24811). Publications using its results must include the notice:
Copyright © 2025, University of Oxford.
---------------------------------------------------------------------
