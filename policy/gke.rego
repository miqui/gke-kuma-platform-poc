# Conftest rules for `terraform show -json tfplan` output.
#   terraform plan -out tfplan && terraform show -json tfplan > plan.json
#   conftest test plan.json -p policy/
package main

import rego.v1

clusters := [rc |
	some rc in input.planned_values.root_module.child_modules[_].resources
	rc.type == "google_container_cluster"
]

all_clusters := array.concat(clusters, [rc |
	some rc in input.planned_values.root_module.resources
	rc.type == "google_container_cluster"
])

required_labels := {"env", "owner", "managed-by"}

deny contains msg if {
	some c in all_clusters
	not c.values.private_cluster_config[0].enable_private_nodes == true
	msg := sprintf("%s: private nodes must be enabled", [c.address])
}

deny contains msg if {
	some c in all_clusters
	not c.values.private_cluster_config[0].enable_private_endpoint == true
	msg := sprintf("%s: public master endpoint not allowed (enable_private_endpoint must be true)", [c.address])
}

deny contains msg if {
	some c in all_clusters
	some b in c.values.master_authorized_networks_config[0].cidr_blocks
	b.cidr_block == "0.0.0.0/0"
	msg := sprintf("%s: master authorized networks must not include 0.0.0.0/0", [c.address])
}

deny contains msg if {
	some c in all_clusters
	not c.values.workload_identity_config[0].workload_pool
	msg := sprintf("%s: Workload Identity must be configured", [c.address])
}

deny contains msg if {
	some c in all_clusters
	some l in required_labels
	not c.values.resource_labels[l]
	msg := sprintf("%s: missing required label %q", [c.address, l])
}
