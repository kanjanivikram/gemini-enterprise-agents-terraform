output "rules" {
  description = "Names of the rules."
  value       = keys(google_vertex_ai_semantic_governance_policy.this)
}
