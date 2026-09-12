# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'time'

RSpec.describe 'Postgres escaped-path interoperability' do
  it 'reads the shared logical values, physical fields, and unchanged metric identifier' do
    scope = ENV['TRIFLE_PATH_INTEROP_SCOPE']
    skip 'TRIFLE_PATH_INTEROP_SCOPE not set' unless scope
    raise 'Invalid test scope' unless scope.match?(/\Apaths_[a-z0-9_]+\z/)
    require 'pg'
    count = Integer(ENV.fetch('TRIFLE_PATH_INTEROP_COUNT'))
    client = PG.connect(ENV.fetch('POSTGRES_DSN'))
    begin
      unless client.exec_params('SELECT to_regclass($1)', [scope]).first.fetch('to_regclass')
        Trifle::Stats::Driver::Postgres.setup!(client, table_name: scope)
      end
      driver = Trifle::Stats::Driver::Postgres.new(client, table_name: scope)
      fixture = JSON.parse(File.read(File.expand_path('../fixtures/stats-paths-v1.json', __dir__))).fetch('packing_cases').first
      key = Trifle::Stats::Nocturnal::Key.new(key: 'cross.language::job', granularity: '1h', at: Time.utc(2026))
      driver.inc(keys: [key], values: fixture.fetch('input')) if ENV['TRIFLE_PATH_INTEROP_WRITE'] == '1'
      physical = fixture.fetch('storage').transform_values { |value| value * count }
      expect(driver.get(keys: [key])).to eq([driver.class.unpack(hash: physical)])
      row = client.exec_params("SELECT data FROM #{scope} WHERE key = $1", [key.join('::')]).first
      expect(JSON.parse(row.fetch('data'))).to eq(physical)
      system_key = Trifle::Stats::Nocturnal::Key.new(key: '__system__key__', granularity: '1h', at: Time.utc(2026))
      expect(driver.get(keys: [system_key]).first.fetch('keys')).to eq('cross.language::job' => count)
    ensure
      client.close
    end
  end
end
