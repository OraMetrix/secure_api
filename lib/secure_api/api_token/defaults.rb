require 'openssl'

module ApiToken
  # Helper to access the configuration.
  module Defaults
    KEY_CACHE = {} # rubocop:disable Style/MutableConstant -- intentionally mutable, guarded by KEY_CACHE_MUTEX
    KEY_CACHE_MUTEX = Mutex.new
    private_constant :KEY_CACHE, :KEY_CACHE_MUTEX

    private

    # Drops all cached derived keys.
    # @return [void]
    def clear_derived_keys
      KEY_CACHE_MUTEX.synchronize { KEY_CACHE.clear }
      nil
    end

    # Returns a cached derived key, deriving it once per unique set of inputs.
    # The cache key contains all derivation inputs, so config changes invalidate it.
    # @param cache_key [Array] All inputs of the key derivation
    # @yieldreturn [String] Freshly derived key
    # @return [String]
    def derived_key(cache_key)
      KEY_CACHE_MUTEX.synchronize do
        KEY_CACHE[cache_key] ||= yield.freeze
      end
    end

    def pass_phrase
      SecureApi.configuration.secure_api_pass_phrase
    end

    # Salt for key derivation (minimum 8 bytes recommended)
    # @return [String]
    def salt
      SecureApi.configuration.secure_api_salt
    end

    # Derives (once per config) the key used by the current encryption.
    # @return [String]
    def key
      derived_key([:sha512, pass_phrase, salt, key_iterations, key_length]) do
        OpenSSL::PKCS5.pbkdf2_hmac(pass_phrase, salt, key_iterations, key_length, 'sha512')
      end
    end

    # 60 * 10 => ten minutes slop between server times
    # @return [Integer]
    def time_tolerance_seconds
      600
    end

    # @return [String]
    def prefix
      SecureApi.configuration.secure_api_prefix
    end

    # @return [String]
    def suffix
      SecureApi.configuration.secure_api_suffix
    end

    # @return [Integer]
    def timestamp
      Time.now.utc.to_i
    end

    # @return [String]
    def cipher_name
      SecureApi.configuration.secure_api_cipher_name
    end

    # @return [Integer]
    def key_iterations
      SecureApi.configuration.secure_api_key_iterations
    end

    # @return [Integer]
    def key_length
      SecureApi.configuration.secure_api_key_length
    end

    # @return [Integer]
    def auth_tag_length
      SecureApi.configuration.secure_api_auth_tag_length
    end

    # Enables legacy token creation format (CBC + static IV from salt).
    # @return [Boolean]
    def legacy_encryption_enabled?
      SecureApi.configuration.secure_api_enable_legacy_encryption
    end

    # Legacy cipher for backward-compatible decryption/encryption.
    # @return [String]
    def legacy_cipher_name
      SecureApi.configuration.secure_api_legacy_cipher_name
    end

    # PBKDF2 iterations used by legacy SHA1 key derivation.
    # @return [Integer]
    def legacy_key_iterations
      SecureApi.configuration.secure_api_legacy_key_iterations
    end

    # Derives (once per config) the legacy key used by pre-GCM tokens.
    # @return [String]
    def legacy_key
      derived_key([:sha1, pass_phrase, salt, legacy_key_iterations, key_length]) do
        OpenSSL::PKCS5.pbkdf2_hmac_sha1(pass_phrase, salt, legacy_key_iterations, key_length)
      end
    end
  end
end
