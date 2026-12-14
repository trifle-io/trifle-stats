# frozen_string_literal: true

require_relative 'path'
require_relative 'nocturnal/key'

module Trifle
  module Stats
    module Writes
      module Driver
        def inc(keys:, values:)
          write_updates(keys.map { |key| { operation: :inc, key: key, values: values } })
        end

        def set(keys:, values:)
          write_updates(keys.map { |key| { operation: :set, key: key, values: values } })
        end
      end

      class << self
        def action(operation, keys:, values:, tracking_key: nil)
          { operation: operation, keys: keys, values: values, tracking_key: tracking_key, count: 1 }
        end

        def batched?(driver)
          driver.respond_to?(:batch_flush?) && driver.batch_flush?
        end

        def flush(driver, actions, system_tracking:, aggregate: false)
          if batched?(driver)
            driver.write_updates(prepare_batch(actions, system_tracking, aggregate))
          else
            actions.each { |action| write(driver, action, system_tracking: system_tracking) }
          end
        end

        def write(driver, action, system_tracking:) # rubocop:disable Metrics/AbcSize, Metrics/MethodLength
          unless driver.respond_to?(:write_updates)
            return driver.public_send(action[:operation], keys: action[:keys], values: action[:values])
          end

          return driver.write_updates(prepare_batch([action], system_tracking, false)) if batched?(driver)

          updates = action[:keys].flat_map do |key|
            metric = { operation: action[:operation], key: key, values: action[:values] }
            next [metric] unless system_tracking

            system = counter_update(key)
            add_count(system, action[:tracking_key] || key.key, action[:count])
            [metric, system]
          end
          driver.write_updates(updates)
        end

        private

        # Keep metric ordering and system counting in one pass, as in Elixir and Go.
        # rubocop:disable Metrics/AbcSize, Metrics/MethodLength
        # rubocop:disable Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
        def prepare_batch(actions, system_tracking, aggregate)
          metrics = []
          counters = {}
          pending = {}
          actions.each do |action|
            values = action[:values]
            # Buffer already normalized flat and escaped fields into a nested tree.
            mergeable = aggregate && action[:operation] == :inc && numeric_tree?(values)
            action[:keys].each do |key|
              destination = [key.prefix, key.key, key.granularity, key.at]
              if mergeable
                current = pending[destination]
                unless current && compatible?(current, values)
                  current = pending[destination] = {}
                  metrics << { operation: :inc, key: key, values: current }
                end
                add_increments!(current, values)
              else
                pending.delete(destination)
                metrics << { operation: action[:operation], key: key, values: values }
              end
              next unless system_tracking

              counter = counters[[key.granularity, key.at]] ||= counter_update(key)
              add_count(counter, action[:tracking_key] || key.key, action[:count])
            end
          end
          metrics.concat(counters.values)
        end
        # rubocop:enable Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
        # rubocop:enable Metrics/AbcSize, Metrics/MethodLength

        def numeric_tree?(values)
          values.each_value.all? { |value| value.is_a?(Hash) ? numeric_tree?(value) : value.is_a?(Numeric) }
        end

        # Check every overlapping branch before mutating any part of the pending update.
        def compatible?(current, incoming)
          incoming.all? do |key, value|
            existing = current[key]
            next true if existing.nil?

            if value.is_a?(Hash)
              existing.is_a?(Hash) && compatible?(existing, value)
            else
              !existing.is_a?(Hash)
            end
          end
        end

        # Each destination owns its entire tree, including newly added branches.
        def add_increments!(current, incoming)
          incoming.each do |key, value|
            if value.is_a?(Hash)
              add_increments!(current[key] ||= {}, value)
            else
              current[key] = current.key?(key) ? current[key] + value : value
            end
          end
        end

        def counter_update(key)
          system = Nocturnal::Key.new(key: '__system__key__', granularity: key.granularity, at: key.at)
          { operation: :inc, key: system, values: { count: 0, keys: {} } }
        end

        def add_count(counter, tracking_key, count)
          values = counter[:values]
          values[:count] += count
          segment = Path.escape_segment(tracking_key)
          values[:keys][segment] = values[:keys].fetch(segment, 0) + count
        end
      end
    end
  end
end
