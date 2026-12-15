# Demo data: the scenario this project exists for. Ahmed and Omar both build bulk upload,
# in different squads, and nobody notices until the pull requests meet.
#
#   bin/rails db:seed        then sign in as admin@example.com / password123
#   bin/rails standup:run    to raise the alerts
return if User.exists? && !ENV["FORCE_SEED"]

setting = Setting.current
setting.update!(company_name: "Acme School", timezone: "UTC", setup_completed_at: Time.current)
today = StandupTickJob.reviewed_date(setting)

squads = %w[Students Teachers Payments].index_with { |name| Squad.find_or_create_by!(name: name) }
people = {
  "Admin" => [ "admin@example.com", "admin", "Students" ],
  "Ahmed" => [ "ahmed@example.com", "member", "Students" ],
  "Omar" => [ "omar@example.com", "member", "Teachers" ],
  "Sara" => [ "sara@example.com", "lead", "Payments" ],
  "Mona" => [ "mona@example.com", "member", "Payments" ]
}.to_h do |name, (email, role, squad)|
  user = User.find_or_initialize_by(email_address: email)
  user.update!(name: name, role: role, squad: squads[squad], password: "password123", invitation_accepted_at: Time.current)
  [ name, user ]
end
agents = people.transform_values { |user| user.agents.first || user.agents.create!(name: "#{user.name} · Claude Code") }
repo = Repository.find_or_create_by!(remote_url: "github.com/acme/school") { |r| r.name = "acme/school" }

entries = [
  [ "Ahmed", 0, "feature/bulk-upload-students", "in_progress",
    "Bulk upload of students from a spreadsheet, with a preview step and per-row error report.",
    "Built BulkUpload::Importer and BulkUpload::RowValidator, a bulk_uploads table and BulkUploadJob. Parses CSV/XLSX in batches of 500 and upserts students.",
    %w[app/services/bulk_upload/importer.rb app/services/bulk_upload/row_validator.rb app/jobs/bulk_upload_job.rb app/models/student.rb db/schema.rb],
    %w[BulkUpload::Importer BulkUpload::RowValidator BulkUploadJob bulk_uploads], %w[bulk-upload csv-import students] ],
  [ "Omar", 0, "feature/teachers-import", "in_progress",
    "Teachers can be imported in bulk from an Excel sheet; admins see which rows failed.",
    "Added Teachers::BulkImport service with its own spreadsheet parser and TeacherImportJob, plus an imports table to track progress and row errors.",
    %w[app/services/teachers/bulk_import.rb app/jobs/teacher_import_job.rb app/models/teacher.rb db/schema.rb],
    %w[Teachers::BulkImport TeacherImportJob imports], %w[bulk-upload csv-import teachers] ],
  [ "Sara", 1, "refactor/permissions", "in_progress",
    "Reworked how roles and permissions are checked so finance roles can be scoped per school.",
    "Replaced Permission.allowed? with Permission::Resolver and added Permission::Upsert for bulk upserts of role grants. Changed the permissions table (new scope column).",
    %w[app/models/permission.rb app/models/permission/resolver.rb app/models/permission/upsert.rb app/policies/application_policy.rb db/schema.rb],
    %w[Permission::Resolver Permission::Upsert permissions], %w[permissions roles refactor] ],
  [ "Omar", 1, "feature/teachers-import", "in_progress",
    "Only school admins may import teachers.",
    "Added an import_teachers permission by extending Permission.allowed? and the application policy.",
    %w[app/models/permission.rb app/policies/application_policy.rb],
    %w[Permission.allowed? permissions], %w[permissions teachers] ],
  [ "Mona", 0, "feature/invoice-pdf", "done",
    "Invoices can be downloaded as PDF.",
    "Added InvoicePdf renderer and a download endpoint GET /invoices/:id.pdf.",
    %w[app/services/invoice_pdf.rb app/controllers/invoices_controller.rb],
    %w[InvoicePdf GET\ /invoices/:id.pdf], %w[invoices pdf] ]
]
entries.each_with_index do |(who, days_ago, branch, status, product, tech, files, artifacts, topics), index|
  Compacts::Ingest.new(agent: agents[who], params: {
    session_id: "seed-#{index}", work_date: (today - days_ago).iso8601, repository_remote: repo.remote_url,
    branch: branch, status: status, product_summary: product, tech_summary: tech,
    files: files, artifacts: artifacts, topics: topics
  }).call
end
puts "Seeded #{Compact.count} entries for #{today}. Sign in as admin@example.com / password123, then run: bin/rails standup:run"
