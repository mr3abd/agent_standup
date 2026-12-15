# langchainrb logs every request at info level by default; keep the app log readable.
Rails.application.config.after_initialize do
  Langchain.logger.level = Logger::WARN if defined?(Langchain)
end
