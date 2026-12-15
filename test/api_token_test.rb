require 'test_helper'

class ApiTokenTest < Minitest::Test
  def setup
    ::ApiToken.clear_key_cache!
    SecureApi.configure do |config|
      config.secure_api_pass_phrase = 'test pass phrase'
      config.secure_api_salt = '012345678901'
      config.secure_api_cipher_name = 'AES-256-GCM'
      config.secure_api_key_iterations = 200_000
      config.secure_api_key_length = 32
      config.secure_api_enable_legacy_encryption = false
    end
    @token = ::ApiToken.create
  end

  def test_it_should_create_a_url_safe_string_as_a_token
    assert_equal String, @token.class
  end

  def test_a_token_with_the_correct_info_and_time_stamp_lt_10_mins_old_is_valid
    assert ApiToken.valid?(@token)
  end

  def test_other_ciphers
    SecureApi.configure do |config|
      config.secure_api_pass_phrase = 'test pass phrase'
      config.secure_api_salt = '0123456789014444'
      config.secure_api_cipher_name = 'AES-256-CBC'
      config.secure_api_key_iterations = 200_000
      config.secure_api_key_length = 32
    end
    ::ApiToken.valid?(::ApiToken.create)
  end

  def test_a_nil_toke_is_invalid
    refute ApiToken.valid?(nil)
  end

  def test_a_non_base64_string_is_invalid
    refute ApiToken.valid?("random_attempt_at_url_token")
  end

  def test_an_base64_string_not_created_by_ApiToken_is_invalid
    invalid_base64_string = "b0D8U3jdeUXFs0vgQrVZbupnqb5d0UDo8cDd-iazDCs="
    refute ApiToken.valid?(invalid_base64_string)
  end

  def test_a_token_with_the_correct_info_and_time_stamp_gt_10_mins_old_is_invalid
    eleven_minutes_from_now = Time.now.utc.to_i + (60 * 11)
    ApiToken.stub(:timestamp, eleven_minutes_from_now) do
      refute ApiToken.valid?(@token)
    end
  end

  def test_a_token_with_a_future_timestamp_beyond_tolerance_is_invalid
    twenty_minutes_ago = Time.now.utc.to_i - (60 * 20)
    ApiToken.stub(:timestamp, twenty_minutes_ago) do
      refute ApiToken.valid?(@token)
    end
  end

  def test_a_token_with_a_future_timestamp_within_tolerance_is_valid
    nine_minutes_ago = Time.now.utc.to_i - (60 * 9)
    ApiToken.stub(:timestamp, nine_minutes_ago) do
      assert ApiToken.valid?(@token)
    end
  end

  def test_legacy_encryption_and_decryption_when_enabled
    SecureApi.configure do |config|
      config.secure_api_pass_phrase = 'test pass phrase'
      config.secure_api_salt = '0123456789014444'
      config.secure_api_enable_legacy_encryption = true
    end

    legacy_token = ::ApiToken.create
    assert ::ApiToken.valid?(legacy_token)
  end

  def test_legacy_decryption_fallback_works_without_config
    SecureApi.configure do |config|
      config.secure_api_pass_phrase = 'test pass phrase'
      config.secure_api_salt = '0123456789014444'
      config.secure_api_enable_legacy_encryption = true
    end
    legacy_token = ::ApiToken.create

    SecureApi.configure do |config|
      config.secure_api_pass_phrase = 'test pass phrase'
      config.secure_api_salt = '0123456789014444'
      config.secure_api_cipher_name = 'AES-256-GCM'
      config.secure_api_key_iterations = 200_000
      config.secure_api_key_length = 32
      config.secure_api_enable_legacy_encryption = false
    end

    assert ::ApiToken.valid?(legacy_token)
  end

  def test_new_encryption_remains_configurable
    SecureApi.configure do |config|
      config.secure_api_pass_phrase = 'test pass phrase'
      config.secure_api_salt = '0123456789014444'
      config.secure_api_enable_legacy_encryption = false
      config.secure_api_cipher_name = 'AES-256-GCM'
      config.secure_api_key_iterations = 200_000
      config.secure_api_key_length = 32
    end

    token = ::ApiToken.create
    assert ::ApiToken.valid?(token)
  end

  def test_legacy_mode_validates_legacy_tokens_without_deriving_the_current_key
    configure_legacy(true)
    ::ApiToken.clear_key_cache!
    legacy_token = ::ApiToken.create

    OpenSSL::PKCS5.stub(:pbkdf2_hmac, ->(*) { raise 'current key must not be derived' }) do
      assert ::ApiToken.valid?(legacy_token)
    end
  end

  def test_legacy_mode_still_accepts_current_tokens
    configure_legacy(false)
    current_token = ::ApiToken.create

    configure_legacy(true)
    assert ::ApiToken.valid?(current_token)
  end

  def test_malformed_decryption_falls_back_to_the_other_format_in_legacy_mode
    configure_legacy(false)
    current_token = ::ApiToken.create

    configure_legacy(true)
    ::ApiToken.stub(:decrypt_legacy, 'garbage that passed CBC padding') do
      assert ::ApiToken.valid?(current_token)
    end
  end

  def test_malformed_decryption_falls_back_to_the_other_format_in_current_mode
    configure_legacy(true)
    legacy_token = ::ApiToken.create

    configure_legacy(false)
    ::ApiToken.stub(:decrypt_current, 'garbage that passed CBC padding') do
      assert ::ApiToken.valid?(legacy_token)
    end
  end

  def test_malformed_decryption_in_both_formats_is_invalid
    ::ApiToken.stub(:decrypt_current, 'garbage') do
      ::ApiToken.stub(:decrypt_legacy, 'garbage') do
        refute ::ApiToken.valid?(@token)
      end
    end
  end

  def test_current_key_is_derived_only_once
    configure_legacy(false)
    ::ApiToken.clear_key_cache!

    assert_equal 1, count_calls(:pbkdf2_hmac) {
      5.times { assert ::ApiToken.valid?(::ApiToken.create) }
    }
  end

  def test_legacy_key_is_derived_only_once
    configure_legacy(true)
    ::ApiToken.clear_key_cache!

    assert_equal 1, count_calls(:pbkdf2_hmac_sha1) {
      5.times { assert ::ApiToken.valid?(::ApiToken.create) }
    }
  end

  def test_warm_key_cache_derives_both_keys_up_front
    configure_legacy(false)
    ::ApiToken.clear_key_cache!

    # pbkdf2_hmac_sha1 delegates to pbkdf2_hmac, so both keys are counted here.
    assert_equal 2, count_calls(:pbkdf2_hmac) { ::ApiToken.warm_key_cache! }

    OpenSSL::PKCS5.stub(:pbkdf2_hmac, ->(*) { raise 'key must come from the cache' }) do
      assert ::ApiToken.valid?(::ApiToken.create)

      configure_legacy(true)
      assert ::ApiToken.valid?(::ApiToken.create)
    end
  end

  def test_config_change_invalidates_cached_key
    configure_legacy(false)
    token = ::ApiToken.create

    SecureApi.configure { |config| config.secure_api_pass_phrase = 'another pass phrase' }
    refute ::ApiToken.valid?(token)
  end

  private

  def configure_legacy(enabled)
    SecureApi.configure do |config|
      config.secure_api_pass_phrase = 'test pass phrase'
      config.secure_api_salt = '0123456789014444'
      config.secure_api_cipher_name = 'AES-256-GCM'
      config.secure_api_key_iterations = 200_000
      config.secure_api_key_length = 32
      config.secure_api_enable_legacy_encryption = enabled
    end
  end

  def count_calls(method_name, &block)
    calls = 0
    original = OpenSSL::PKCS5.method(method_name)
    counting = lambda do |*args|
      calls += 1
      original.call(*args)
    end
    OpenSSL::PKCS5.stub(method_name, counting, &block)
    calls
  end
end
