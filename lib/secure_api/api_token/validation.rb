require 'openssl'
require 'base64'

module ApiToken
  module Validation
    private

    # Decodes a URL-safe Base64 token payload.
    # @param url_token [String, nil] URL-safe Base64 encoded token value
    # @return [String, nil] Raw decoded bytes or nil when input is invalid
    def decode_url_token(url_token)
      return nil unless url_token
      Base64.urlsafe_decode64(url_token)
    rescue ArgumentError
      nil
    end

    # Decrypts a token, trying the format matching the legacy flag first
    # and the other format as fallback.
    # @param url_token [String, nil] URL-safe Base64 encoded token value
    # @return [String, nil] Decrypted token payload or nil when decryption fails
    def decrypted_token(url_token)
      hex_string = decode_url_token(url_token)
      return nil unless hex_string

      if legacy_encryption_enabled?
        well_formed_token(decrypt_legacy(hex_string)) || well_formed_token(decrypt_current(hex_string))
      else
        well_formed_token(decrypt_current(hex_string)) || well_formed_token(decrypt_legacy(hex_string))
      end
    end

    # Guards against a wrong-format decryption that accidentally yields valid padding.
    # @param clear_token [String, nil] Decrypted payload
    # @return [String, nil] The token when it has the expected format, otherwise nil
    def well_formed_token(clear_token)
      clear_token if clear_token&.match?(/\A#{Regexp.escape(prefix)}[0-9]+#{Regexp.escape(suffix)}\z/)
    end

    # Decrypts a payload using the current format where IV is prepended.
    # @param hex_string [String] Raw decoded token payload bytes
    # @return [String, nil] Decrypted plaintext or nil when decryption fails
    def decrypt_current(hex_string)
      iv_length = OpenSSL::Cipher.new(cipher_name).iv_len
      return nil if hex_string.bytesize < iv_length

      iv = hex_string[0...iv_length]
      remaining_data = hex_string[iv_length..-1]

      decrypter = OpenSSL::Cipher.new(cipher_name)
      decrypter.decrypt
      decrypter.key = key
      decrypter.iv = iv

      if decrypter.authenticated?
        return nil if remaining_data.bytesize < auth_tag_length

        auth_tag = remaining_data[-auth_tag_length..-1]
        decrypter.auth_tag = auth_tag
        ciphertext = remaining_data[0...-auth_tag_length]
      else
        ciphertext = remaining_data
      end

      clear_token = decrypter.update ciphertext
      clear_token << decrypter.final
      clear_token
    rescue OpenSSL::Cipher::CipherError
      nil
    end

    # Decrypts a payload using the legacy format with static IV from salt.
    # @param hex_string [String] Raw decoded token payload bytes
    # @return [String, nil] Decrypted plaintext or nil when decryption fails
    def decrypt_legacy(hex_string)
      decrypter = OpenSSL::Cipher.new(legacy_cipher_name)
      return nil unless salt.bytesize == decrypter.iv_len

      decrypter.decrypt
      decrypter.key = legacy_key
      decrypter.iv = salt

      clear_token = decrypter.update hex_string
      clear_token << decrypter.final
      clear_token
    rescue OpenSSL::Cipher::CipherError, ArgumentError
      nil
    end

    # Verifies token timestamp is within allowed tolerance.
    # @param clear_token [String] Decrypted token payload
    # @return [Boolean] True when token age is within tolerance
    def within_time_tolerance(clear_token)
      clear_token[/#{prefix}([0-9]+)#{suffix}/]
      token_time = $1 || 0
      elapsed_time = timestamp.to_i - token_time.to_i
      elapsed_time.abs < time_tolerance_seconds
    end
  end
end
