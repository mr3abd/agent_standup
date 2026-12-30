module ApplicationHelper
  SEVERITY_CLASSES = { "high" => "bg-red-100 text-red-800", "medium" => "bg-amber-100 text-amber-800", "low" => "bg-slate-100 text-slate-700" }.freeze
  KIND_CLASSES = {
    "duplicate" => "bg-purple-100 text-purple-800", "conflict" => "bg-rose-100 text-rose-800",
    "dependency" => "bg-sky-100 text-sky-800", "reusable" => "bg-emerald-100 text-emerald-800"
  }.freeze
  STATUS_CLASSES = {
    "open" => "bg-indigo-100 text-indigo-800", "acknowledged" => "bg-amber-100 text-amber-800",
    "resolved" => "bg-emerald-100 text-emerald-800", "dismissed" => "bg-slate-100 text-slate-600",
    "completed" => "bg-emerald-100 text-emerald-800", "running" => "bg-sky-100 text-sky-800", "failed" => "bg-red-100 text-red-800",
    "done" => "bg-emerald-100 text-emerald-800", "in_progress" => "bg-sky-100 text-sky-800", "planned" => "bg-violet-100 text-violet-800"
  }.freeze

  def badge(text, classes) = tag.span(text, class: "badge #{classes}")
  def severity_badge(severity) = badge(severity.capitalize, SEVERITY_CLASSES.fetch(severity, SEVERITY_CLASSES["low"]))
  def kind_badge(alert) = badge(alert.kind_label, KIND_CLASSES.fetch(alert.kind, "bg-slate-100 text-slate-700"))
  def status_badge(status) = badge(status.to_s.humanize, STATUS_CLASSES.fetch(status.to_s, "bg-slate-100 text-slate-700"))
  def snooze_date(alert) = alert.snoozed_until.in_time_zone(setting.timezone).to_date.to_fs(:long)
  def snooze_badge(alert) = (badge("Snoozed until #{snooze_date(alert)}", "bg-slate-200 text-slate-700") if alert.snoozed?)

  # Says where an entry came from. A pull request entry links to the pull request itself.
  def source_badge(compact)
    case compact.source
    when "pull_request"
      label = "PR ##{compact.pull_request_number}"
      classes = "badge bg-violet-100 text-violet-800"
      return tag.span(label, class: classes) unless compact.pr_url.to_s.start_with?("http")
      link_to "#{label} ↗", compact.pr_url, class: "#{classes} hover:bg-violet-200", target: "_blank", rel: "noopener", title: "Open the pull request"
    when "plan" then badge("Announced plan", "bg-slate-100 text-slate-600")
    else tag.span("Agent", class: "badge bg-slate-100 text-slate-600", title: compact.agent&.name)
    end
  end

  def nav_link(label, path, active:, count: nil)
    link_to path, class: "nav-link #{"nav-link-active" if active}" do
      safe_join([ tag.span(label), (tag.span(count, class: "badge bg-indigo-100 text-indigo-700") if count.to_i.positive?) ].compact)
    end
  end

  def ago(time) = time ? "#{time_ago_in_words(time)} ago" : "never"

  def page_title(title, subtitle = nil, &actions)
    content_for(:title, "#{title} · Agent Stand-Up")
    tag.div(class: "mb-6 flex flex-wrap items-start justify-between gap-3") do
      safe_join([
        tag.div { safe_join([ tag.h1(title, class: "text-xl font-semibold text-slate-900"), (tag.p(subtitle, class: "mt-1 text-sm text-slate-500") if subtitle) ].compact) },
        (tag.div(class: "flex items-center gap-2", &actions) if actions)
      ].compact)
    end
  end

  def form_errors(record)
    return if record.nil? || record.errors.empty?
    tag.div(class: "mb-4 rounded-md border border-red-200 bg-red-50 px-3 py-2 text-sm text-red-800") do
      tag.ul { safe_join(record.errors.full_messages.map { |message| tag.li(message) }) }
    end
  end

  # The stand-up digest is simple generated markdown: headings, bullets, bold and italics.
  def render_digest(markdown)
    html = +""
    in_list = false
    close_list = -> { html << "</ul>" if in_list; in_list = false }
    markdown.to_s.each_line(chomp: true) do |line|
      text = inline_markdown(line.sub(/\A\s*(#+|-)\s*/, ""))
      case line
      when /\A## / then close_list.call; html << "<h2>#{text}</h2>"
      when /\A# / then close_list.call; html << "<h1>#{text}</h1>"
      when /\A\s*- /
        html << "<ul>" unless in_list
        in_list = true
        html << %(<li#{' class="ml-5 list-[circle] text-slate-500"' if line.start_with?("  ")}>#{text}</li>)
      when /\A\s*\z/ then close_list.call
      else
        in_list && line.start_with?("  ") ? html << %(<li class="list-none text-slate-500">#{text}</li>) : (close_list.call; html << "<p>#{text}</p>")
      end
    end
    close_list.call
    tag.div(html.html_safe, class: "prose-digest text-sm text-slate-700")
  end

  # The GitHub repository people install the Claude Code plugin from. Set PLUGIN_MARKETPLACE to use a fork.
  def plugin_marketplace = ENV["PLUGIN_MARKETPLACE"].presence || "mr3abd/agent_standup"

  def install_command(token)
    url = root_url.chomp("/")
    "mkdir -p ~/.agent-standup && curl -fsSL #{url}/client/agent-standup.js -o ~/.agent-standup/agent-standup.js && " \
      "node ~/.agent-standup/agent-standup.js connect --url #{url} --token #{token}"
  end

  private
    def inline_markdown(text)
      escaped = ERB::Util.html_escape(text)
      escaped.gsub(/\*\*(.+?)\*\*/, '<strong>\1</strong>').gsub(/(?<![\w*])_(.+?)_(?![\w*])/, '<em>\1</em>')
    end
end
