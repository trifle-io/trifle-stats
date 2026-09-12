# frozen_string_literal: true

require_relative '../mixins/packer'

module Trifle
  module Stats
    module Driver
      class Postgres # rubocop:disable Metrics/ClassLength
        include Mixins::Packer
        attr_accessor :client, :table_name, :ping_table_name

        def initialize(client = PG::Connection.new, table_name: 'trifle_stats', joined_identifier: :full, ping_table_name: nil, system_tracking: true) # rubocop:disable Layout/LineLength
          @client = client
          @table_name = table_name
          @ping_table_name = ping_table_name || "#{table_name}_ping"
          @joined_identifier = self.class.normalize_joined_identifier(joined_identifier)
          @system_tracking = system_tracking
          @separator = '::'
        end

        def self.setup!(client = PG::Connection.new, table_name: 'trifle_stats', joined_identifier: :full, ping_table_name: nil) # rubocop:disable Layout/LineLength, Metrics/MethodLength
          ping_table_name ||= "#{table_name}_ping"
          identifier_mode = normalize_joined_identifier(joined_identifier)

          case identifier_mode
          when :full
            client.exec("CREATE TABLE #{table_name} (key VARCHAR(255) PRIMARY KEY, data JSONB NOT NULL DEFAULT '{}'::jsonb)") # rubocop:disable Layout/LineLength
          when :partial
            client.exec("CREATE TABLE #{table_name} (key VARCHAR(255) NOT NULL, at TIMESTAMPTZ NOT NULL, data JSONB NOT NULL DEFAULT '{}'::jsonb, PRIMARY KEY (key, at))") # rubocop:disable Layout/LineLength
          else
            client.exec("CREATE TABLE #{table_name} (key VARCHAR(255) NOT NULL, granularity VARCHAR(255) NOT NULL, at TIMESTAMPTZ NOT NULL, data JSONB NOT NULL DEFAULT '{}'::jsonb, PRIMARY KEY (key, granularity, at))") # rubocop:disable Layout/LineLength

            # Create ping table for separated mode only
            client.exec("CREATE TABLE #{ping_table_name} (key VARCHAR(255) PRIMARY KEY, at TIMESTAMPTZ NOT NULL, data JSONB NOT NULL DEFAULT '{}'::jsonb)") # rubocop:disable Layout/LineLength
          end
        end

        def description
          mode = if @joined_identifier == :full
                   'J'
                 else
                   @joined_identifier == :partial ? 'P' : 'S'
                 end
          "#{self.class.name}(#{mode})"
        end

        attr_reader :separator

        def system_identifier_for(key:)
          key = Nocturnal::Key.new(key: '__system__key__', granularity: key.granularity, at: key.at)
          identifier_for(key)
        end

        def system_data_for(key:, count: 1, tracking_key: nil)
          tracking_key ||= key.key
          self.class.pack(hash: { count: count, keys: { Path.escape_segment(tracking_key) => count } })
        end

        def inc(keys:, values:, count: 1, tracking_key: nil)
          data = self.class.pack(hash: values)
          client.transaction do |c|
            keys.map do |key|
              identifier = identifier_for(key)
              query, params = inc_query(identifier: identifier, data: data)
              c.exec_params(query, params)
              track_system_data(c, key, count, tracking_key)
            end
          end
        end

        def inc_query(identifier:, data:) # rubocop:disable Metrics/AbcSize, Metrics/MethodLength
          columns = identifier.keys.join(', ')
          placeholders = identifier.each_with_index.map { |_, i| "$#{i + 1}" }.join(', ')
          expression = data.inject("to_jsonb(#{table_name}.data)") do |o, (k, v)|
            path = escape_string(k.to_s)
            "jsonb_set(#{o}, ARRAY['#{path}'], (COALESCE(#{table_name}.data->>'#{path}', '0')::numeric + #{numeric_value(k, v)})::text::jsonb)" # rubocop:disable Layout/LineLength
          end

          query = <<-SQL
            INSERT INTO #{table_name} (#{columns}, data) VALUES (#{placeholders}, $#{identifier.size + 1})
            ON CONFLICT (#{columns}) DO UPDATE SET data = #{expression};
          SQL
          [query, query_params(identifier) + [data.to_json]]
        end

        def set(keys:, values:, count: 1, tracking_key: nil)
          data = self.class.pack(hash: values)
          client.transaction do |c|
            keys.map do |key|
              identifier = identifier_for(key)
              query, params = set_query(identifier: identifier, data: data)
              c.exec_params(query, params)
              track_system_data(c, key, count, tracking_key)
            end
          end
        end

        def track_system_data(connection, key, count, tracking_key)
          return unless @system_tracking

          system_data = system_data_for(key: key, count: count, tracking_key: tracking_key)
          query, params = inc_query(identifier: system_identifier_for(key: key), data: system_data)
          connection.exec_params(query, params)
        end

        def set_query(identifier:, data:) # rubocop:disable Metrics/AbcSize, Metrics/MethodLength
          columns = identifier.keys.join(', ')
          placeholders = identifier.each_with_index.map { |_, i| "$#{i + 1}" }.join(', ')
          params = query_params(identifier) + [data.to_json]
          expression = data.inject("to_jsonb(#{table_name}.data)") do |o, (k, v)|
            params << v.to_json
            "jsonb_set(#{o}, ARRAY['#{escape_string(k.to_s)}'], $#{params.size}::jsonb)"
          end

          query = <<-SQL
            INSERT INTO #{table_name} (#{columns}, data) VALUES (#{placeholders}, $#{identifier.size + 1})
            ON CONFLICT (#{columns}) DO UPDATE SET data = #{expression}
          SQL
          [query, params]
        end

        def get(keys:)
          identifiers = keys.map { |key| identifier_for(key) }
          data = get_all(identifiers: identifiers)
          identifiers.map { |identifier| self.class.unpack(hash: data.fetch(identifier, {})) }
        end

        def get_all(identifiers:) # rubocop:disable Metrics/AbcSize
          query, params = get_query(identifiers: identifiers)
          results = client.exec_params(query, params).to_a
          sample = identifiers.first

          results.each_with_object(Hash.new({})) do |r, o|
            identifier = sample.to_h { |k, _| [k, k == :at ? Time.parse(r[k.to_s]) : r[k.to_s]] }

            o[identifier] = JSON.parse(r['data'])
          rescue JSON::ParserError
            nil
          end
        end

        def get_query(identifiers:) # rubocop:disable Metrics/MethodLength
          params = []
          conditions = identifiers.map do |identifier|
            identifier.map do |k, v|
              params << query_param(v)
              "#{k} = $#{params.size}"
            end.join(' AND ')
          end.join(' OR ')

          query = <<-SQL
            SELECT * FROM #{table_name} WHERE #{conditions};
          SQL
          [query, params]
        end

        def ping(key:, values:)
          return [] if @joined_identifier

          data = self.class.pack(hash: { data: values, at: key.at })
          query, params = ping_query(key: key.key, at: key.at, data: data)
          client.transaction do |c|
            c.exec_params(query, params)
          end
        end

        def ping_query(key:, at:, data:)
          query = <<-SQL
            INSERT INTO #{ping_table_name} (key, at, data) VALUES ($1, $2, $3)
            ON CONFLICT (key) DO UPDATE SET at = $2, data = $3::jsonb;
          SQL
          [query, [key.to_s, at.iso8601, data.to_json]]
        end

        def scan(key:)
          return [] if @joined_identifier

          query, params = scan_query(key: key.key)
          result = client.exec_params(query, params).to_a.first
          return [] if result.nil?

          [Time.parse(result['at']), self.class.unpack(hash: JSON.parse(result['data']))]
        rescue JSON::ParserError
          []
        end

        def scan_query(key:)
          query = <<-SQL
            SELECT at, data FROM #{ping_table_name} WHERE key = $1 ORDER BY at DESC LIMIT 1;
          SQL
          [query, [key.to_s]]
        end

        def self.normalize_joined_identifier(value)
          case value
          when nil, :full, 'full', :partial, 'partial'
            value.nil? ? nil : value.to_sym
          else
            raise ArgumentError, 'joined_identifier must be nil, :full, "full", :partial, or "partial"'
          end
        end

        private

        def query_params(identifier)
          identifier.values.map { |value| query_param(value) }
        end

        def query_param(value)
          case value
          when Time
            value.utc.strftime('%Y-%m-%d %H:%M:%S+00')
          when Integer, Float
            value
          else
            value.to_s
          end
        end

        def numeric_value(key, value)
          return value.to_s if value.is_a?(Numeric)

          raise ArgumentError, "increment requires numeric value for key #{key.inspect}"
        end

        def escape_string(value)
          value.gsub("'", "''")
        end

        def build_map_key(data)
          return data[:key] if @joined_identifier == :full
          return "#{data[:key]}::#{data[:at]}" if @joined_identifier == :partial

          "#{data[:key]}::#{data[:granularity]}::#{data[:at]}"
        end

        def build_identifier_key(identifier)
          return identifier[:key] if @joined_identifier == :full
          if @joined_identifier == :partial
            return "#{identifier[:key]}::#{identifier[:at].utc.strftime('%Y-%m-%d %H:%M:%S+00')}"
          end

          "#{identifier[:key]}::#{identifier[:granularity]}::#{identifier[:at].utc.strftime('%Y-%m-%d %H:%M:%S+00')}"
        end

        def identifier_for(key)
          key.identifier(separator, @joined_identifier)
        end
      end
    end
  end
end
