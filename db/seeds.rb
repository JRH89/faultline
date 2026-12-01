puts "Seeding Faultline demo workspace, bundled sample_service repo, approved runbook, and 3 incidents..."
workspace = Demo::Seeder.seed!
puts "Seeded workspace '#{workspace.name}' (#{workspace.incidents.count} incidents, #{workspace.runbooks.approved.count} approved runbooks)."
