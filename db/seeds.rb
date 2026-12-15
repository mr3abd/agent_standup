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
# One entry that came from a pull request (sent by CI) instead of from an agent session.
repo.update!(source: "both")
pull_request = Compact.find_or_initialize_by(session_id: "pr:#{repo.id}:128")
pull_request.update!(
  user: people["Mona"], repository: repo, work_date: today, branch: "feature/invoice-email", status: "in_progress",
  pr_url: "https://github.com/acme/school/pull/128",
  product_summary: "Parents receive their invoice by email as a PDF attachment when it is issued.",
  tech_summary: "Adds InvoiceMailer#issued and SendInvoiceJob, reusing the InvoicePdf renderer. New invoices.emailed_at column so an invoice is not sent twice."
)
pull_request.replace_signals(
  files: %w[app/mailers/invoice_mailer.rb app/jobs/send_invoice_job.rb app/services/invoice_pdf.rb db/schema.rb],
  artifacts: %w[InvoiceMailer#issued SendInvoiceJob invoices.emailed_at], topics: %w[invoices email pdf]
)
# ...and the agent session behind it, written on a differently named local branch. It names the
# pull request, so both are shown and compared as one line of work.
Compacts::Ingest.new(agent: agents["Mona"], params: {
  session_id: "seed-pr-session", work_date: today.iso8601, repository_remote: repo.remote_url, branch: "mona/invoice-mail-wip",
  status: "in_progress", pr_url: "https://github.com/acme/school/pull/128",
  product_summary: "Working out how issued invoices get emailed to parents.",
  tech_summary: "Drafted InvoiceMailer#issued and a job to send it after the invoice is issued; opened pull request 128.",
  files: %w[app/mailers/invoice_mailer.rb app/jobs/send_invoice_job.rb], artifacts: %w[InvoiceMailer#issued SendInvoiceJob], topics: %w[invoices email]
}).call

puts "Seeded #{Compact.count} entries for #{today}. Sign in as admin@example.com / password123, then run: bin/rails standup:run"
