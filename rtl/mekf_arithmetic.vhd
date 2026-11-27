library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mekf_fixed_pkg.all;

entity mekf_arithmetic is
  port (
    clk, reset : in std_logic;
    request_valid : in std_logic;
    request_ready : out std_logic;
    operation : in std_logic_vector(1 downto 0);
    a, b, accumulator : in word_t;
    a_signed, b_signed, result_signed : in std_logic;
    a_fraction, b_fraction, result_fraction : in unsigned(4 downto 0);
    subtract_b, round_floor : in std_logic;
    result_valid : out std_logic;
    result_ready : in std_logic;
    result_data : out word_t
  );
end entity;

architecture rtl of mekf_arithmetic is
  -- Single in-flight request; valid rises eight clocks after acceptance.
  type state_t is (idle, align_stage, compute_stage, shift_stage,
                  round_stage, clip_stage, mac_stage, mac_clip_stage,
                  publish_stage, output_hold);
  signal state : state_t := idle;
  signal operand_a, operand_b : signed(32 downto 0) := (others => '0');
  signal aligned_a, aligned_b : signed(65 downto 0) := (others => '0');
  signal intermediate, shifted, rounded : wide_t := (others => '0');
  signal saved_accumulator, term, final_word, result_reg : word_t := (others => '0');
  signal mac_sum : signed(33 downto 0) := (others => '0');
  signal saved_af, saved_bf, saved_rf : natural range 0 to 31 := 0;
  signal source_fraction : natural range 0 to 63 := 0;
  signal saved_op : std_logic_vector(1 downto 0) := "00";
  signal saved_signed, saved_floor, saved_sub, increment : std_logic := '0';
begin
  request_ready <= '1' when state = idle else '0';
  result_valid <= '1' when state = output_hold else '0';
  result_data <= result_reg;
  process(clk)
    variable fraction, count : natural range 0 to 63;
    variable discarded : boolean;
    variable product : signed(65 downto 0);
  begin
    if rising_edge(clk) then
      if reset = '1' then
        state <= idle;
        operand_a <= (others => '0'); operand_b <= (others => '0');
        aligned_a <= (others => '0'); aligned_b <= (others => '0');
        intermediate <= (others => '0'); shifted <= (others => '0');
        rounded <= (others => '0'); mac_sum <= (others => '0');
        saved_accumulator <= (others => '0'); term <= (others => '0');
        final_word <= (others => '0'); result_reg <= (others => '0');
        saved_af <= 0; saved_bf <= 0; saved_rf <= 0; source_fraction <= 0;
        saved_op <= "00"; saved_signed <= '0'; saved_floor <= '0';
        saved_sub <= '0'; increment <= '0';
      else
        case state is
          when idle =>
            if request_valid = '1' then
              operand_a <= resize(extend_word(a, a_signed), 33);
              operand_b <= resize(extend_word(b, b_signed), 33);
              saved_af <= to_integer(a_fraction); saved_bf <= to_integer(b_fraction);
              saved_rf <= to_integer(result_fraction); saved_op <= operation;
              saved_signed <= result_signed; saved_floor <= round_floor;
              saved_sub <= subtract_b; saved_accumulator <= accumulator;
              state <= align_stage;
            end if;
          when align_stage =>
            if saved_af > saved_bf then fraction := saved_af; else fraction := saved_bf; end if;
            aligned_a <= shift_left(resize(operand_a, 66), fraction - saved_af);
            aligned_b <= shift_left(resize(operand_b, 66), fraction - saved_bf);
            if saved_op = "01" then source_fraction <= fraction;
            elsif saved_op = "10" then source_fraction <= saved_af;
            else source_fraction <= saved_af + saved_bf; end if;
            state <= compute_stage;
          when compute_stage =>
            if saved_op = "01" then
              if saved_sub = '1' then intermediate <= resize(aligned_a - aligned_b, 96);
              else intermediate <= resize(aligned_a + aligned_b, 96); end if;
            elsif saved_op = "10" then intermediate <= resize(operand_a, 96);
            else
              product := operand_a * operand_b;
              intermediate <= resize(product, 96);
            end if;
            state <= shift_stage;
          when shift_stage =>
            increment <= '0';
            if source_fraction > saved_rf then
              count := source_fraction - saved_rf;
              shifted <= shift_right(intermediate, count);
              discarded := false;
              for index in 0 to 62 loop
                if index < count and intermediate(index) = '1' then discarded := true; end if;
              end loop;
              if saved_floor = '0' and intermediate(95) = '1' and discarded then increment <= '1'; end if;
            else shifted <= shift_left(intermediate, saved_rf - source_fraction); end if;
            state <= round_stage;
          when round_stage =>
            if increment = '1' then rounded <= shifted + 1;
            else rounded <= shifted; end if;
            state <= clip_stage;
          when clip_stage =>
            term <= quantize(rounded, 0, 0, saved_signed, '0');
            state <= mac_stage;
          when mac_stage =>
            -- Both operands are already clipped to signed/unsigned32.
            -- A signed34 sum exactly accommodates both interpretations.
            mac_sum <= resize(extend_word(term, saved_signed), 34) +
                       resize(extend_word(saved_accumulator, saved_signed), 34);
            state <= mac_clip_stage;
          when mac_clip_stage =>
            if saved_op = "11" then
              final_word <= quantize(resize(mac_sum,96), 0, 0, saved_signed, '0');
            else final_word <= term; end if;
            state <= publish_stage;
          when publish_stage =>
            result_reg <= final_word; state <= output_hold;
          when output_hold =>
            if result_ready = '1' then state <= idle; end if;
        end case;
      end if;
    end if;
  end process;
end architecture;
