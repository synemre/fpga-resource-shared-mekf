library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use ieee.std_logic_textio.all;
use work.mekf_fixed_pkg.all;
entity tb_full_mekf is end;
architecture simulation of tb_full_mekf is
  signal clk : std_logic := '0';
  signal reset : std_logic := '1';
  signal iv,ir,sv,sr,busy,done,ack,rv,rr,rdv,debug,feedback : std_logic := '0';
  signal ia : unsigned(6 downto 0) := (others=>'0');
  signal ra : unsigned(10 downto 0) := (others=>'0');
  signal idata,rdata : word_t := (others=>'0');
  signal faults : std_logic_vector(1 downto 0);
  type packet_t is array(0 to 98) of word_t;
  type output_t is array(0 to 42) of word_t;
begin
  clk<=not clk after 5 ns;
  dut : entity work.mekf_full_core
    port map(clk,reset,iv,ir,ia,idata,sv,sr,feedback,faults,busy,done,ack,rv,rr,ra,debug,rdv,rdata);
  tests : process
    file input_file : text open read_mode is "vectors/inputs.txt";
    file check_file : text open read_mode is "vectors/checks.txt";
    file output_file : text open read_mode is "vectors/outputs.txt";
    file control_file : text open read_mode is "vectors/controls.txt";
    file summary : text;
    variable row,checks,outputs,controls,report_line : line;
    variable packet : packet_t;
    variable expected_outputs : output_t;
    variable expected,observed : word_t;
    variable address,cycles,probe_count,output_count,feedback_count : natural := 0;
    variable transaction_total,expected_probes,expected_feedback : natural;
    variable mode,expected_cycles,words_to_check,expected_faults : natural;
    variable max_cycles : natural := 0;
    procedure tick is
    begin wait until rising_edge(clk);wait for 1 ns;end procedure;
    procedure do_reset is
    begin
      wait until falling_edge(clk);reset<='1';iv<='0';sv<='0';rv<='0';ack<='0';
      tick;
      assert busy='0' and done='0' and sr='0' and rdv='0' and faults="00"
        report "Full core reset state" severity failure;
      wait until falling_edge(clk);reset<='0';
    end procedure;
    procedure write_word(index:natural;value:word_t) is
    begin
      wait until falling_edge(clk);ia<=to_unsigned(index,7);idata<=value;iv<='1';
      wait for 1 ns;assert ir='1' report "Input word not accepted" severity failure;
      tick;iv<='0';
    end procedure;
    procedure load_packet(use_feedback:natural) is
    begin
      if use_feedback=1 then feedback<='1';else feedback<='0';end if;
      for index in 0 to 98 loop
        if use_feedback=0 or index<3 or index>45 then write_word(index,packet(index));end if;
      end loop;
      wait for 1 ns;assert sr='1' report "Complete packet not ready" severity failure;
    end procedure;
    procedure launch is
    begin
      wait until falling_edge(clk);sv<='1';tick;sv<='0';
      assert busy='1' and done='0' and ir='0' and sr='0' report "Start handshake" severity failure;
    end procedure;
    procedure read_word(index:natural;is_debug:std_logic;variable value:out word_t) is
    begin
      wait until falling_edge(clk);ra<=to_unsigned(index,11);debug<=is_debug;rv<='1';
      wait for 1 ns;assert rr='1' report "Read request rejected" severity failure;
      tick;rv<='0';
      tick;assert rdv='1' and done='1' report "Read response latency" severity failure;
      value:=rdata;
      tick;assert rdv='0' and rdata=value report "Read data hold" severity failure;
    end procedure;
    procedure abort_after(delay:natural) is
    begin
      load_packet(0);launch;
      for cycle in 1 to delay loop tick;end loop;
      assert busy='1' and done='0' report "Abort point not busy" severity failure;
      do_reset;
      for cycle in 1 to 28000 loop
        tick;assert done='0' and busy='0' and sr='0' report "Stale completion after reset" severity failure;
      end loop;
    end procedure;
  begin
    wait for 200 ns;do_reset;
    readline(control_file,controls);
    read(controls,transaction_total);read(controls,expected_probes);read(controls,expected_feedback);
    readline(input_file,row);for index in 0 to 98 loop hread(row,packet(index));end loop;
    -- Feedback cannot use stale/uninitialized RAM after reset.
    feedback<='1';
    for index in 0 to 98 loop
      if index<3 or index>45 then write_word(index,packet(index));end if;
    end loop;
    wait for 1 ns;assert sr='0' report "Feedback accepted without initialized state" severity failure;
    sv<='1';tick;assert busy='0' report "Uninitialized feedback started" severity failure;
    sv<='0';do_reset;feedback<='0';
    wait until falling_edge(clk);ia<=to_unsigned(127,7);iv<='1';tick;
    assert ir='0' report "Invalid input address accepted" severity failure;iv<='0';
    for index in 0 to 97 loop write_word(index,packet(index));end loop;
    write_word(0,not packet(0));
    assert sr='0' report "Duplicate falsely completed packet" severity failure;
    sv<='1';tick;assert busy='0' and done='0' report "Incomplete start accepted" severity failure;
    sv<='0';do_reset;
    abort_after(15);abort_after(3682);
    for transaction in 0 to transaction_total-1 loop
      if transaction>0 then
        readline(input_file,row);for index in 0 to 98 loop hread(row,packet(index));end loop;
      end if;
      readline(control_file,controls);read(controls,mode);read(controls,expected_cycles);
      read(controls,words_to_check);read(controls,expected_faults);
      load_packet(mode);launch;cycles:=0;
      ia<=to_unsigned(0,7);idata<=not packet(0);iv<='1';sv<='1';feedback<=not feedback;
      loop
        tick;cycles:=cycles+1;
        assert ir='0' and sr='0' report "Busy packet accepted" severity failure;
        exit when done='1';
        assert busy='1' and cycles<expected_cycles+64 report "Full core cycle budget" severity failure;
      end loop;
      iv<='0';sv<='0';
      assert cycles=expected_cycles report "Full core latency expected " & integer'image(expected_cycles) &
        " actual " & integer'image(cycles) severity failure;
      assert unsigned(faults)=expected_faults report "Full core fault policy mismatch" severity failure;
      if cycles>max_cycles then max_cycles:=cycles;end if;
      if mode=1 then feedback_count:=feedback_count+1;end if;
      for stall in 1 to 5 loop tick;assert done='1' and busy='0' report "Done not held" severity failure;end loop;
      ra<=to_unsigned(2047,11);debug<='0';rv<='1';tick;
      assert rr='0' and rdv='0' report "Invalid output address accepted" severity failure;rv<='0';
      readline(check_file,checks);
      for word_index in 1 to words_to_check loop
        read(checks,address);hread(checks,expected);read_word(address,'1',observed);
        assert observed=expected report "Probe tx=" & integer'image(transaction) &
          " address=" & integer'image(address) & " expected=" & to_hstring(expected) &
          " actual=" & to_hstring(observed) severity failure;
        probe_count:=probe_count+1;
      end loop;
      readline(output_file,outputs);
      for index in 0 to 42 loop
        hread(outputs,expected_outputs(index));read_word(index,'0',observed);
        assert observed=expected_outputs(index) report "Output tx=" & integer'image(transaction) &
          " index=" & integer'image(index) & " expected=" & to_hstring(expected_outputs(index)) &
          " actual=" & to_hstring(observed) severity failure;
        output_count:=output_count+1;
      end loop;
      if transaction mod 100=0 then
        wait until falling_edge(clk);debug<='0';ra<=to_unsigned(0,11);rv<='1';tick;
        ra<=to_unsigned(1,11);tick;assert rdv='1' and rdata=expected_outputs(0)
          report "First consecutive read" severity failure;
        rv<='0';tick;assert rdv='1' and rdata=expected_outputs(1)
          report "Second consecutive read" severity failure;tick;
      end if;
      wait until falling_edge(clk);ack<='1';tick;ack<='0';
      assert done='0' and sr='0' and busy='0' report "Acknowledgment did not clear packet" severity failure;
      if transaction_total<100 or (transaction+1) mod 100=0 then
        report "FULL_MEKF_TRANSACTION_PASS " & integer'image(transaction+1) & " cycles=" & integer'image(cycles);
      end if;
    end loop;
    -- Reset while state feedback is being copied, then require initialization again.
    load_packet(1);launch;for cycle in 1 to 10 loop tick;end loop;do_reset;
    feedback<='1';tick;assert sr='0' report "Reset retained state validity" severity failure;
    -- Reset a completed blocked transaction as well.
    load_packet(0);launch;
    for cycle in 1 to 28000 loop tick;exit when done='1';end loop;
    assert done='1' report "Blocked completion not present" severity failure;
    do_reset;for cycle in 1 to 20 loop tick;assert done='0' report "Blocked done survived reset" severity failure;end loop;
    assert probe_count=expected_probes and output_count=43*transaction_total and feedback_count=expected_feedback
      report "Full core coverage count" severity failure;
    file_open(summary,"simulation_pass.txt",write_mode);
    write(report_line,string'("transactions "));write(report_line,transaction_total);writeline(summary,report_line);
    write(report_line,string'("probe_words "));write(report_line,probe_count);writeline(summary,report_line);
    write(report_line,string'("output_words "));write(report_line,output_count);writeline(summary,report_line);
    write(report_line,string'("feedback_transactions "));write(report_line,feedback_count);writeline(summary,report_line);
    write(report_line,string'("max_compute_cycles "));write(report_line,max_cycles);writeline(summary,report_line);
    write(report_line,string'("PASS"));writeline(summary,report_line);file_close(summary);
    report "ALL_FULL_MEKF_TESTS_PASS";std.env.finish;wait;
  end process;
  watchdog : process
  begin wait for 100 sec;assert false report "Full core watchdog" severity failure;wait;end process;
end architecture;
