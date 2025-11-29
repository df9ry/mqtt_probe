with Ada.Text_IO;
with Ada.Calendar;
with Ada.Exceptions;
with Ada.Directories;
with Ada.Strings.Fixed;
with Config; use Config;
with mqtt;

procedure MQTT_Probe is
   use Ada.Text_IO;
   use Ada.Calendar;
   use Ada.Strings.Fixed;

   --  Konfigurationsdaten
   type Broker_Config is record
      Host        : String (1 .. 100) := (others => ' ');
      Port        : Natural := 1883;
      Username    : String (1 .. 50) := (others => ' ');
      Password    : String (1 .. 50) := (others => ' ');
      Timeout     : Duration := 5.0;
      Retry_Count : Natural := 3;
      Retry_Delay : Duration := 1.0;
   end record;

   Config_File_Paths : constant array (1 .. 3) of String (1 .. 30) :=
     (1 => "/etc/mqtt_probe.conf          ",
      2 => "/etc/mqtt/mqtt_probe.conf     ",
      3 => "./mqtt_probe.conf             ");

   Configuration : Broker_Config;
   Config_Loaded : Boolean := False;

   function Load_Config return Boolean is
   begin
      --  Prüfe welche Konfigurationsdatei existiert
      for Path of Config_File_Paths loop
         declare
            Clean_Path : constant String :=
              Path (Path'First .. Path'First + Index (Path, " ") - 2);
         begin
            if Ada.Directories.Exists (Clean_Path) then
               Put_Line ("Lade Konfiguration: " & Clean_Path);

               --  INI Datei laden
               Open (File, Clean_Path);

               --  Broker-Einstellungen lesen
               Config.Host :=
                 Get (File, "broker", "host", "localhost")
                 & String'
                     ((51 - Get (File, "broker",
                                       "host",
                                       "localhost")'Length) =>
                        ' ');
               Config.Port :=
                 Natural'Value (Get (File, "broker", "port", "1883"));
               Config.Username :=
                 Get (File, "broker", "username", "")
                 & String'
                     ((51 - Get (File, "broker", "username", "")'Length) =>
                        ' ');
               Config.Password :=
                 Get (File, "broker", "password", "")
                 & String'
                     ((51 - Get (File, "broker", "password", "")'Length) =>
                        ' ');
               Config.Timeout :=
                 Duration'Value (Get (File, "broker", "timeout", "5.0"));

               --  Settings lesen
               Config.Retry_Count :=
                 Natural'Value (Get (File, "settings", "retry_count", "3"));
               Config.Retry_Delay :=
                 Duration'Value (Get (File, "settings", "retry_delay", "1.0"));

               Close (File);
               return True;
            end if;
         end;
      end loop;

      return False;

   exception
      when E : others =>
         Put_Line
           ("Fehler beim Laden der Konfiguration: "
            & Ada.Exceptions.Exception_Message (E));
         if Is_Open (File) then
            Close (File);
         end if;
         return False;
   end Load_Config;

   function Test_Connection
     (Config : Broker_Config; Attempt : Positive) return Boolean
   is
      use Ada.Exceptions;

      Client               : MQTT.Client.Client;
      Start_Time, End_Time : Time;

      --  Dummy Message Handler
      procedure Dummy_Handler
        (Client : in out MQTT.Client.Client; Message : MQTT.Messages.Message)
      is
      begin
         null;
      end Dummy_Handler;

   begin
      Put
        ("Versuch "
         & Positive'Image (Attempt)
         & ": Verbinde mit "
         & Config.Host
             (Config.Host'First
              .. Config.Host'First + Index (Config.Host, " ") - 2)
         & "... ");

      Start_Time := Clock;

      begin
         --  Client konfigurieren
         Client.Set_Message_Handler (Dummy_Handler'Access);

         --  Mit Authentifizierung verbinden
         --  Achtung: mqttlib könnte Set_Credentials anders implementieren

         --  Client.Set_Credentials(Config.Username, Config.Password);

         Client.Connect (Config.Host, Config.Port);

         --  Kurze Pause für Verbindungsstabilisierung
         delay 0.5;

         --  Test-Publish (optional)
         --  declare
         --     Payload : constant Ada.Streams.Stream_Element_Array :=
         --       (1 => Character'Pos('T'),
         --        2 => Character'Pos('e'),
         --        3 => Character'Pos('s'),
         --        4 => Character'Pos('t'));
         --  begin
         --     Client.Publish("test/connectivity", Payload,
         --                    MQTT.Messages.At_Least_Once);
         --  end;

         --  Verbindung erfolgreich
         End_Time := Clock;
         Put_Line
           ("✅ ERFOLG (" & Duration'Image (End_Time - Start_Time) & "s)");

         --  Ordentlich trennen
         Client.Disconnect;
         return True;

      exception
         when E : others =>
            End_Time := Clock;
            Put_Line
              ("❌ FEHLG (" & Duration'Image (End_Time - Start_Time) & "s)");
            Put_Line ("   Fehler: " & Exception_Message (E));
            return False;
      end;

   end Test_Connection;

   procedure Print_Config_Summary (Config : Broker_Config) is
   begin
      Put_Line ("Konfiguration:");
      Put_Line
        ("  Host: "
         & Config.Host
             (Config.Host'First
              .. Config.Host'First + Index (Config.Host, " ") - 2));
      Put_Line ("  Port: " & Natural'Image (Config.Port));
      Put_Line
        ("  Username: "
         & (if Config.Username (Config.Username'First) = ' '
            then "<keiner>"
            else
              Config.Username
                (Config.Username'First
                 .. Config.Username'First
                    + Index (Config.Username, " ")
                    - 2)));
      Put_Line ("  Timeout: " & Duration'Image (Config.Timeout) & "s");
      Put_Line
        ("  Retry: " & Natural'Image (Config.Retry_Count) & " Versuche");
      New_Line;
   end Print_Config_Summary;

begin
   Put_Line ("🔌 MQTT BROKER CONNECTIVITY CHECK");
   Put_Line ("=" & String'("=") * 50);

   --  Konfiguration laden
   if not Load_Config then
      Put_Line ("❌ Keine Konfigurationsdatei gefunden in:");
      for Path of Config_File_Paths loop
         Put_Line
           ("   - " & Path (Path'First .. Path'First + Index (Path, " ") - 2));
      end loop;
      Set_Exit_Status (2);
      return;
   end if;

   Print_Config_Summary (Config);

   --  Verbindungstest mit Retry-Mechanismus
   for Attempt in 1 .. Config.Retry_Count loop
      if Test_Connection (Config, Attempt) then
         Set_Exit_Status (0);  -- Erfolg
         return;
      end if;

      --  Warte vor nächstem Versuch (außer beim letzten)
      if Attempt < Config.Retry_Count then
         delay Config.Retry_Delay;
      end if;
   end loop;

   --  Alle Versuche fehlgeschlagen
   Put_Line ("💥 Alle Verbindungsversuche fehlgeschlagen!");
   Set_Exit_Status (1);  -- Fehler

end MQTT_Probe;
