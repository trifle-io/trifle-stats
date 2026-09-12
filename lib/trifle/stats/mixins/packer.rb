# frozen_string_literal: true

require 'bigdecimal'
require_relative '../path'
require_relative '../path/codec'

module Trifle
  module Stats
    module Mixins
      module Packer
        def self.included(base)
          base.extend ClassMethods
        end

        module ClassMethods
          def pack(hash:, prefix: nil)
            pack_fields(hash, prefix.nil? ? [] : Path.segments(prefix), :input)
          end

          # Flatten decoded values into public escaped paths, not storage keys.
          def pack_tree(hash:)
            pack_fields(hash, [], :tree)
          end

          def pack_fields(hash, prefix, mode) # rubocop:disable Metrics/AbcSize, Metrics/MethodLength
            hash.inject({}) do |o, (k, v)|
              segments = mode == :tree ? [k.to_s] : Path.segments(k.to_s)
              segments = [''] if segments.empty?
              path = prefix + segments
              if v.instance_of?(Hash)
                o.update(
                  pack_fields(v, path, mode)
                )
              else
                key = mode == :tree ? Path.join(path) : path.map { |segment| Path::Codec.encode(segment) }.join('.')
                o.update({ key => v })
              end
            end
          end

          def unpack(hash:)
            hash.inject({}) do |out, (key, v)|
              deep_merge(
                out,
                key.split('.', -1).reverse.inject(decode_tree(v)) { |o, k| { Path::Codec.decode(k) => o } }
              )
            end
          end

          def decode_tree(value)
            case value
            when Hash
              value.to_h { |key, child| [Path::Codec.decode(key.to_s), decode_tree(child)] }
            else
              value
            end
          end

          def deep_merge(this_hash, other_hash, &block)
            deep_merge!(this_hash.dup, other_hash, &block)
          end

          def deep_merge!(this_hash, other_hash, &block)
            this_hash.merge!(other_hash) do |key, this_val, other_val|
              if this_val.is_a?(Hash) && other_val.is_a?(Hash)
                deep_merge(this_val, other_val, &block)
              elsif block_given?
                block.call(key, this_val, other_val)
              else
                other_val
              end
            end
          end

          def normalize(object)
            case object
            when Hash
              object.each_with_object({}) do |(key, value), result|
                result[key.to_s] = normalize(value)
              end
            when Array
              object.map { |v| normalize(v) }
            else
              BigDecimal(object)
            end
          end
        end
      end
    end
  end
end
