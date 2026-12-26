output "all_agents" {
  description = "All agents in the project, as an IAM principal set."
  value       = local.all_agents
}

output "coordinator" {
  description = "Resource name of the coordinator, for the app."
  value       = google_vertex_ai_reasoning_engine.coordinator.name
}

output "engines" {
  description = "Resource names of all agents."
  value = merge(
    { for name, agent in google_vertex_ai_reasoning_engine.specialist : name => agent.name },
    { coordinator = google_vertex_ai_reasoning_engine.coordinator.name },
  )
}

output "names" {
  description = "Display names of all agents."
  value = merge(
    { for name, agent in google_vertex_ai_reasoning_engine.specialist : name => agent.display_name },
    { coordinator = google_vertex_ai_reasoning_engine.coordinator.display_name },
  )
}

output "principals" {
  description = "Each agent's identity, as an IAM principal."
  value       = local.principals
}
