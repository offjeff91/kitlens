require "active_support/core_ext/integer/time"

Rails.application.configure do
  config.enable_reloading = true
  config.eager_load = false
  config.consider_all_requests_local = true
  config.server_timing = true
  config.action_controller.perform_caching = false
  config.cache_store = :memory_store
  config.active_support.deprecation = :log
  config.assets.quiet = true
  config.action_view.annotate_rendered_view_with_filenames = true
  config.action_controller.raise_on_missing_callback_actions = true

  # Extra hostnames allowed besides localhost, comma separated: APP_HOSTS="my-host.example,192.0.2.10"
  ENV["APP_HOSTS"].to_s.split(",").map(&:strip).reject(&:empty?).each { config.hosts << _1 }
end
