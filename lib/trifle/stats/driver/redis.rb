# frozen_string_literal: true

require_relative '../mixins/packer'
require_relative '../writes'

module Trifle
  module Stats
    module Driver
      class Redis
        include Mixins::Packer
        include Writes::Driver
        attr_accessor :client, :prefix, :separator

        def initialize(client, prefix: 'trfl')
          @client = client
          @prefix = prefix
          @separator = '::'
        end

        def description
          "#{self.class.name}(J)"
        end

        def write_updates(updates) # rubocop:disable Metrics/AbcSize, Metrics/MethodLength
          client.pipelined do |pipeline|
            updates.each do |row|
              key = row.fetch(:key).dup
              key.prefix = prefix
              packed = self.class.pack(hash: row.fetch(:values))
              if row.fetch(:operation) == :inc
                packed.each { |field, delta| pipeline.hincrby(key.join(separator), field, delta) }
              else
                pipeline.hmset(key.join(separator), *packed)
              end
            end
          end
        end

        def get(keys:)
          results = client.pipelined do |pipeline|
            keys.each do |key|
              key.prefix = prefix
              pipeline.hgetall(key.join(separator))
            end
          end

          results.map { |hash| self.class.unpack(hash: hash) }
        end

        def ping(*)
          []
        end

        def scan(*)
          []
        end
      end
    end
  end
end
