output "cluster_id" {
  value = oci_containerengine_cluster.oke.id
}

output "compartment_id" {
  value = oci_core_vcn.vcn.compartment_id
}

output "node_pool_id" {
  value = [for np in oci_containerengine_node_pool.vm_standard_a1_flex : np.id]
}

output "node_id" {
  value = merge([for np in oci_containerengine_node_pool.vm_standard_a1_flex : {
    for node in np.nodes : node.private_ip => node.id
  }]...)
}

output "terraform_user_id" {
  value = oci_identity_user.terraform.id
}

output "clustersecretstore_oci" {
  value = yamlencode({
    apiVersion = "external-secrets.io/v1",
    kind       = "ClusterSecretStore",
    metadata = {
      name = "oci",
    },
    spec = {
      provider = {
        oracle = {
          vault         = oci_kms_vault.vault.id
          region        = "uk-london-1"
          principalType = "InstancePrincipal"
        }
      }
    }
  })
}
