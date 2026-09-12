# frozen_string_literal: true

RSpec.shared_examples 'an escaped-path storage driver' do |string_values: false|
  # Redis intentionally returns string leaves; do not coerce actual reads and
  # accidentally hide changes to field names or the driver's return contract.
  define_method(:expected_storage_values) do |values|
    values.transform_values do |value|
      if value.is_a?(Hash)
        expected_storage_values(value)
      else
        string_values ? value.to_s : value
      end
    end
  end

  it 'round-trips shared fields on insert, repeated updates, and partial set' do
    fixture = JSON.parse(File.read(File.expand_path('../fixtures/stats-paths-v1.json', __dir__)))
                  .fetch('packing_cases').first
    key = Trifle::Stats::Nocturnal::Key.new(key: 'Trifle.Jobs.Worker', granularity: '1h', at: Time.utc(2026))

    2.times { driver.set(keys: [key], values: fixture.fetch('input')) }
    expect(driver.get(keys: [key])).to eq([expected_storage_values(fixture.fetch('logical'))])
    driver.inc(keys: [key], values: Trifle::Stats::Path.escape_keys(fixture.fetch('logical')))
    doubled = fixture.fetch('storage').transform_values { |value| value * 2 }
    expected = driver.class.unpack(hash: doubled)
    expect(driver.get(keys: [key])).to eq([expected_storage_values(expected)])
    driver.set(keys: [key], values: { 'jobs.test\.rb' => 50 })
    expected['jobs']['test.rb'] = 50
    expect(driver.get(keys: [key])).to eq([expected_storage_values(expected)])
  end

  it 'round-trips escaped beam fields where supported' do
    key = Trifle::Stats::Nocturnal::Key.new(key: 'escaped_status', at: Time.utc(2026))
    driver.ping(key: key, values: { 'jobs.test\.rb' => 2, 'jobs.\*' => 5 })
    result = driver.scan(key: key)
    next if result.empty? # Existing no-op drivers/modes remain unsupported.

    expect(result.first).to eq(key.at)
    values = result.last.fetch('data', result.last)
    expect(values).to eq('jobs' => { 'test.rb' => 2, '*' => 5 })
  end
end
