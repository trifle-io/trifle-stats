require 'trifle/stats'

RSpec.describe 'Stats writes to Mongo' do
  let(:collection) { double('Mongo collection') }
  let(:config) do
    Trifle::Stats::Configuration.new.tap do |config|
      config.driver = Trifle::Stats::Driver::Mongo.new({ 'trifle_stats' => collection })
      config.granularities = %w[1m 1h 1d 1w 1mo 1y]
      config.buffer_duration = 0
    end
  end
  let(:at) { Time.utc(2026, 1, 1) }
  let(:bulks) { [] }

  before do
    allow(collection).to receive(:bulk_write) do |operations, options|
      expect(options[:ordered]).to eq(true)
      bulks << operations.map { |operation| operation.fetch(:update_many) }
    end
  end

  after { config.reset_buffer! }

  it 'batches the flush and sums each shared system bucket' do
    256.times do |index|
      Trifle::Stats.track(key: "metric_#{index}", at: at, values: { requests: 1 }, config: config)
    end

    expect(bulks.size).to eq(1)
    updates = bulks.first
    expect(updates.size).to eq(1542)
    counters = updates.last(6)
    expect(counters.map { |row| row[:filter][:key] }).to all(start_with('__system__key__::'))
    expect(counters.map { |row| row[:update]['$inc']['data.count'] }).to eq([256] * 6)
  end

  [true, false].each do |aggregation|
    it "preserves attribution and sets with aggregation #{aggregation}" do
      config.granularities = %w[1m 1h]
      config.buffer_aggregate = aggregation
      Trifle::Stats.track(key: 'orders.v1', at: at, values: { n: 1.5 }, config: config)
      Trifle::Stats.track(key: 'payments', at: at, values: { n: 1 }, config: config)
      Trifle::Stats.track(key: 'orders.v1', at: at + 60, values: { n: 2.5 }, untracked: true, config: config)
      Trifle::Stats.assert(key: 'orders.v1', at: at + 60, values: { n: 10 }, config: config)
      Trifle::Stats.track(key: 'orders.v1', at: at + 60, values: { n: 2 }, config: config)
      config.storage.flush!

      updates = bulks.fetch(0)
      expect(updates.size).to eq(aggregation ? 12 : 13)
      hour = updates.select { |row| row[:filter][:key].start_with?('orders.v1::1h::') }
      expect(hour.map { |row| row[:update] }).to eq(
        aggregation ? [{ '$inc' => { 'data.n' => 4.0 } }, { '$set' => { 'data.n' => 10 } }, { '$inc' => { 'data.n' => 2 } }] :
          [{ '$inc' => { 'data.n' => 1.5 } }, { '$inc' => { 'data.n' => 2.5 } }, { '$set' => { 'data.n' => 10 } }, { '$inc' => { 'data.n' => 2 } }]
      )
      system_hour = updates.find { |row| row[:filter][:key].start_with?('__system__key__::1h::') }
      expect(system_hour[:update]['$inc']).to eq(
        'data.count' => 5, 'data.keys.orders%2Ev1' => 3, 'data.keys.payments' => 1, 'data.keys.__untracked__' => 1
      )
    end
  end

  it 'applies system tracking to immediate Stats calls and keeps raw driver writes raw' do
    config.buffer_enabled = false
    config.granularities = %w[1h]
    Trifle::Stats.track(key: 'orders', at: at, values: { n: 1 }, config: config)
    config.system_tracking = false
    Trifle::Stats.track(key: 'orders', at: at, values: { n: 1 }, config: config)
    driver_key = Trifle::Stats::Nocturnal::Key.new(key: 'orders', granularity: '1h', at: at)
    config.driver.inc(keys: [driver_key], values: { n: 1 })
    expect(bulks.map(&:size)).to eq([2, 1, 1])
  end
end
