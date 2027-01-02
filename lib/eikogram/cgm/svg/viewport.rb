# frozen_string_literal: true

module Eikogram
  module Cgm
    module Svg
      # Keep the viewBox in VDC units. The first corner is bottom left
      # even when either coordinate decreases towards the second corner.
      class Viewport
        def initialize(vdc_type)
          side = vdc_type == :real ? 1 : 32_767
          set_bounds(0, 0, side, side)
        end

        def extent=(extent)
          first = extent.first_corner
          last = extent.second_corner
          set_bounds(first.x, first.y, last.x, last.y)
        end

        def scaling=(scaling)
          if scaling.mode == :metric && !scaling.scale_factor.positive?
            raise Unsupported, "non-positive metric scale factor"
          end

          @scale = scaling.mode == :metric ? scaling.scale_factor : nil
        end

        def point(point)
          x = (point.x - @left) * @x_direction
          y = (point.y - @top) * @y_direction
          "#{Svg.number(x)},#{Svg.number(y)}"
        end

        def nominal_width
          [@width, @height].max.quo(1000)
        end

        def stroke_width(size)
          case size.mode
          when :absolute then size.value
          when :scaled then size.value * nominal_width
          when :fractional then size.value * @width
          when :millimetre
            return size.value.quo(@scale) if @scale

            raise Unsupported, "millimetre width without metric scaling"
          else raise Unsupported, "unsupported #{size.mode} width"
          end
        end

        def wrap(body)
          box = "0 0 #{Svg.number(@width)} #{Svg.number(@height)}"
          %(<svg xmlns="http://www.w3.org/2000/svg" viewBox="#{box}") \
            "#{dimensions}>\n#{body}</svg>\n"
        end

        private

        def set_bounds(left, bottom, right, top)
          if left == right || bottom == top
            raise Unsupported, "zero-area VDC extent"
          end

          @left = left
          @top = top
          @width = (right - left).abs
          @height = (top - bottom).abs
          @x_direction = right <=> left
          @y_direction = bottom <=> top
        end

        def dimensions
          return unless @scale

          width = Svg.number(@width * @scale)
          height = Svg.number(@height * @scale)
          %( width="#{width}mm" height="#{height}mm")
        end
      end
    end
  end
end
