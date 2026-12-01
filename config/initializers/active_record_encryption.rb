# Configure ActiveRecord Encryption from ENV with deterministic development/test/build fallbacks.
require_prod_keys = Rails.env.production? && ENV["SECRET_KEY_BASE_DUMMY"].blank?

Rails.application.config.active_record.encryption.primary_key =
  ENV.fetch("ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY") do
    require_prod_keys ? raise("Missing ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY") : "faultline_dev_primary_key_32_chars_min_001"
  end

Rails.application.config.active_record.encryption.deterministic_key =
  ENV.fetch("ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY") do
    require_prod_keys ? raise("Missing ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY") : "faultline_dev_deterministic_key_32_chars_002"
  end

Rails.application.config.active_record.encryption.key_derivation_salt =
  ENV.fetch("ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT") do
    require_prod_keys ? raise("Missing ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT") : "faultline_dev_key_derivation_salt_32_chr_003"
  end
