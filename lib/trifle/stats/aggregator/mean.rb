# frozen_string_literal: true

module Trifle
  module Stats
    class Aggregator
      class Mean
        Trifle::Stats::Series.register_aggregator(:mean, self)

        def aggregate(series:, path:, slices: 1)
          return [] if series[:at].empty?

          keys = Path.segments(path)
          result = series[:values].map do |data|
            data.dig(*keys)
          end
          sliced(result: result, slices: slices)
        end

        private

        def sliced(result:, slices:)
          result[(result.count - (result.count / slices * slices))..].each_slice(result.count / slices).map do |slice|
            sum = slice.compact.sum
            count = slice.compact.count

            count.zero? ? 0 : sum / count
          end
        end
      end
    end
  end
end
