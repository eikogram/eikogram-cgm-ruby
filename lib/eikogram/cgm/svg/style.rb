# frozen_string_literal: true

module Eikogram
  module Cgm
    module Svg
      # Line and edge attributes are independent, even for a hollow polygon.
      class Style
        class Stroke
          DASHES = {
            1 => [].freeze, 2 => [4, 2].freeze, 3 => [1, 2].freeze,
            4 => [4, 2, 1, 2].freeze, 5 => [4, 2, 1, 2, 1, 2].freeze
          }.freeze

          attr_writer :colour, :width

          def initialize
            @colour = "#000000"
            @dashes = DASHES.fetch(1)
          end

          def type=(type)
            @dashes = DASHES.fetch(type) do
              raise Unsupported, "unsupported stroke type #{type}"
            end
          end

          def attributes(default_width)
            width = @width || default_width
            stroke = %(stroke="#{@colour}" stroke-width="#{Svg.number(width)}")
            return stroke if @dashes.empty?

            pattern = @dashes.map { |n| Svg.number(n * width) }.join(" ")
            %(#{stroke} stroke-dasharray="#{pattern}")
          end
        end

        attr_writer :colour_maximum
        attr_reader :edge_visible

        def initialize(viewport)
          @viewport = viewport
          @colour_maximum = (1 << State::DEFAULT_COLOUR_BITS) - 1
          @line = Stroke.new
          @edge = Stroke.new
          @edge_visible = false
          @interior = :hollow
          @fill = "#000000"
        end

        def apply(element)
          parameter = element.parameters
          case element.name
          when "INTERIOR STYLE" then self.interior = parameter.meaning
          when "FILL COLOUR" then @fill = colour(parameter)
          when "EDGE VISIBILITY" then @edge_visible = parameter.meaning == :on
          else apply_stroke(element.name, parameter)
          end
        end

        def line
          @line.attributes(@viewport.nominal_width)
        end

        def edge
          @edge.attributes(@viewport.nominal_width)
        end

        def area
          fill = @interior == :solid ? @fill : "none"
          %(fill="#{fill}" fill-rule="evenodd")
        end

        def hollow?
          @interior == :hollow
        end

        def boundary
          width = Svg.number(@viewport.nominal_width)
          %(stroke="#{@fill}" stroke-width="#{width}")
        end

        private

        def apply_stroke(name, parameter)
          stroke = name.start_with?("LINE ") ? @line : @edge
          case name
          when "LINE TYPE", "EDGE TYPE" then stroke.type = parameter.value
          when "LINE WIDTH", "EDGE WIDTH" then stroke.width = width(parameter)
          when "LINE COLOUR", "EDGE COLOUR"
            stroke.colour = colour(parameter)
          else raise Unsupported, "unsupported attribute"
          end
        end

        def width(parameter)
          unless parameter.value.positive?
            raise Unsupported, "non-positive width"
          end

          @viewport.stroke_width(parameter)
        end

        def interior=(style)
          unless %i[hollow solid empty].include?(style)
            raise Unsupported, "unsupported #{style} interior"
          end

          @interior = style
        end

        def colour(parameter)
          if parameter.mode == :indexed
            return %w[#ffffff #000000].fetch(parameter.value) do
              raise Unsupported, "unresolved colour index #{parameter.value}"
            end
          end

          direct_colour(parameter.value)
        end

        def direct_colour(components)
          if components.max > @colour_maximum
            raise Unsupported, "colour component exceeds #{@colour_maximum}"
          end

          rgb = components.map { |n| (n * 255).quo(@colour_maximum).round }
          "##{rgb.pack('C*').unpack1('H*')}"
        end
      end
    end
  end
end
