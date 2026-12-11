classdef PKTankApp_final < matlab.apps.AppBase
% PKTankApp_final  Pharmacokinetic Tank System - real-time acquisition & visualization
%
%   Run with:   PKTankApp_final
%   Opens on the Sensor Calibration tab (follow User Manual Section 6). Calibrate (or load a
%   previous calibration) first; the PK Experiment tab then uses that equation.
%
%   Uses MATLAB Support Package for Arduino Hardware (no Arduino IDE).
%   Arduino Uno: Tank 1=A0, Tank 2=A1, optional Tank 3=A2.
%   Hardware mode records raw sensor voltage (V) and converts it to
%   concentration (% w/v) using a logarithmic standard-curve calibration:
%        V = slope * ln(C) + intercept   -->   C = exp((V - intercept)/slope)
%   Dosing settings are metadata only in hardware mode; no pump is controlled.
%
    % ------------------------------------------------------------ UI handles
    properties (Access = public)
        UIFigure        matlab.ui.Figure
        StartButton     matlab.ui.control.Button
        StopButton      matlab.ui.control.Button
        ResetButton     matlab.ui.control.Button
        SaveButton      matlab.ui.control.Button
        RateSpinner     matlab.ui.control.Spinner
        DurationSpinner matlab.ui.control.Spinner
        DoseTypeDrop    matlab.ui.control.DropDown
        DoseVolEdit     matlab.ui.control.NumericEditField
        DoseRateEdit    matlab.ui.control.NumericEditField
        DoseLabel       matlab.ui.control.Label
        ConfigDrop      matlab.ui.control.DropDown
        PortDrop        matlab.ui.control.DropDown
        ConnLamp        matlab.ui.control.Lamp
        ConnLabel       matlab.ui.control.Label
        ConnectButton   matlab.ui.control.Button
        PlotAxes        matlab.ui.control.UIAxes
        DataTable       matlab.ui.control.Table
        ValueLabels     % 1x3 array of uilabel
        TilePanels      % 1x3 array of uipanel (sensor tiles)
        TileGrid        matlab.ui.container.GridLayout
        DiagramAxes     matlab.ui.control.UIAxes
        NotesArea       matlab.ui.control.TextArea
        UnitLabels      % 1x3 array of uilabel (unit text under each tile value)
        DisplayDrop     matlab.ui.control.DropDown
        CalEqLabel      matlab.ui.control.Label
        CalR2Label      matlab.ui.control.Label
        CalRangeLabel   matlab.ui.control.Label
        CalViewButton   matlab.ui.control.Button
        CalStateLabel   matlab.ui.control.Label
        MainTabs        matlab.ui.container.TabGroup
        CalTab          matlab.ui.container.Tab
        PKTab           matlab.ui.container.Tab
        CalSubTabs      matlab.ui.container.TabGroup
        CalPart1Tab     matlab.ui.container.Tab
        CalPart2Tab     matlab.ui.container.Tab
        CalPart3Tab     matlab.ui.container.Tab
        CalProtocolArea matlab.ui.control.TextArea
        CalLoadPrevButton matlab.ui.control.Button
        CalTypeEqButton matlab.ui.control.Button
        UploadDataButton matlab.ui.control.Button
        CalStockConcEdit matlab.ui.control.NumericEditField
        CalStockVolEdit matlab.ui.control.NumericEditField
        CalWaterVolEdit matlab.ui.control.NumericEditField
        CalTransferVolEdit matlab.ui.control.NumericEditField
        CalDilutionArea matlab.ui.control.TextArea
        CalDilutionTable matlab.ui.control.Table
        CalSampleDrop   matlab.ui.control.DropDown
        CalTakeButton   matlab.ui.control.Button
        CalStatusLabel  matlab.ui.control.Label
        CalMeasTable    matlab.ui.control.Table
        CalAxes         matlab.ui.control.UIAxes
        CalResultArea   matlab.ui.control.TextArea
        CalAcceptButton matlab.ui.control.Button
        AITab           matlab.ui.container.Tab
        AIPresetDrop    matlab.ui.control.DropDown
        AIQuestionArea  matlab.ui.control.TextArea
        AIRowsSpinner   matlab.ui.control.Spinner
        AIPreviewArea   matlab.ui.control.TextArea
        AIRefreshButton matlab.ui.control.Button
        AICopyButton    matlab.ui.control.Button
        AISaveButton    matlab.ui.control.Button
        AIStatusLabel   matlab.ui.control.Label
    end

    % ------------------------------------------------------------ app state
    properties (Access = private)
        Lines                       % 1x3 line handles
        Arduino = []                % MATLAB arduino support-package object
        IsConnected = false
        Running = false
        Timer = []
        T0                          % tic handle for real-time clock
        T = zeros(0,1)              % time (min)
        C = zeros(0,3)              % raw sensor readings (volts)
        Conc = zeros(0,3)           % calibrated concentration (% w/v)
        WarnedRange = false         % one-time out-of-range warning per run
        % ---- calibration results (set by applyCalibrationFit)
        IsCalibrated = false
        CalSlope = NaN
        CalIntercept = NaN
        CalR2 = NaN
        CalConcs = []               % standards used in the fit, > 0 (% w/v)
        CalMeanV = []               % mean voltage at each standard (V)
        CalRepConc = []             % individual standard concentrations (% w/v)
        CalRepVolt = []             % individual standard voltages (V)
        % ---- calibration-tab working data
        CalMeas = NaN(5,3)          % rows: baseline, Cup A-D; cols: trials 1-3 (V)
        CalCupPct = NaN(4,1)        % calculated cup concentrations A-D (% w/v)
        CalDilReady = false         % true once the dilutions were calculated
        CalPendingFit = []          % fit waiting for the user to accept it
        nTanks = 2
        LogLines = {}
    end

    properties (Constant, Access = private)
        BaudRate   = 9600
        TankColors = [0.00 0.45 0.74; 0.85 0.33 0.10; 0.93 0.69 0.13]
        TankTints  = [0.84 0.91 0.98; 1.00 0.89 0.84; 1.00 0.95 0.80]
        Navy       = [0.05 0.22 0.40]
        % ---- PREVIOUS CALIBRATION (used by 'Skip: Load Previous Calibration' if no
        % saved calibration file exists). Earlier standard curve: serial 1:2 dilutions
        % of 0.9 % w/v saline; concentrations are in % w/v; blank (water) read 0 V.
        PrevCalConcData = [0; 0; 0; ...
                       0.45; 0.45; 0.45; ...
                       0.225; 0.225; 0.225; ...
                       0.1125; 0.1125; 0.1125; ...
                       0.05625; 0.05625; 0.05625]    % % w/v
        PrevCalVoltData = [0; 0; 0; ...
                       2.3412; 2.3460; 2.3412; ...
                       2.0332; 2.0381; 2.0332; ...
                       1.1095; 1.1144; 1.1290; ...
                       0.5572; 0.5621; 0.5621]       % V
        CalSampleNames = {'Distilled water (baseline)','Cup A','Cup B','Cup C','Cup D'}
    end

    % ============================================================ BUILD UI
    methods (Access = private)

        function createComponents(app)
            app.UIFigure = uifigure('Visible','off', ...
                'Position',[80 40 1120 820], ...
                'Name','PK Tank System - MATLAB App', ...
                'Color',[0.94 0.95 0.96]);
            app.UIFigure.CloseRequestFcn = createCallbackFcn(app,@UIFigureCloseRequest,true);

            main = uigridlayout(app.UIFigure,[3 1],'RowHeight',{66,44,'1x'}, ...
                'Padding',[0 0 0 0],'RowSpacing',0);

            % ---- header
            hdr = uipanel(main,'BackgroundColor',app.Navy,'BorderType','none');
            hg  = uigridlayout(hdr,[2 1],'RowHeight',{'1x','1x'}, ...
                'Padding',[16 6 16 6],'RowSpacing',0,'BackgroundColor',app.Navy);
            uilabel(hg,'Text','Pharmacokinetic Tank System','FontSize',22, ...
                'FontWeight','bold','FontColor','w');
            uilabel(hg,'Text','Sensor Calibration, Real-Time Data Acquisition and Visualization', ...
                'FontSize',13,'FontColor','w');

            % ---- Arduino connection bar (shared by both tabs)
            barColor = [0.86 0.89 0.93];
            bar = uipanel(main,'BorderType','none','BackgroundColor',barColor);
            bg = uigridlayout(bar,[1 6],'ColumnWidth',{105,190,100,24,100,'1x'}, ...
                'Padding',[12 8 12 8],'ColumnSpacing',8,'BackgroundColor',barColor);
            uilabel(bg,'Text','Arduino (Uno):','FontWeight','bold');
            app.PortDrop = uidropdown(bg,'Items',{'No ports found'});
            app.PortDrop.DropDownOpeningFcn = createCallbackFcn(app,@(~,~)refreshPorts(app),true);
            app.ConnectButton = uibutton(bg,'Text','Connect', ...
                'ButtonPushedFcn',createCallbackFcn(app,@ConnectButtonPushed,true));
            app.ConnLamp = uilamp(bg,'Color',[0.85 0.15 0.15]);
            app.ConnLabel = uilabel(bg,'Text','Disconnected');
            app.CalStateLabel = uilabel(bg,'Text','Calibration: NOT CALIBRATED','FontWeight','bold', ...
                'FontColor',[0.75 0.10 0.10],'HorizontalAlignment','right');

            % ---- tabs: calibration first, then the PK experiment
            app.MainTabs = uitabgroup(main);
            app.MainTabs.SelectionChangedFcn = createCallbackFcn(app,@MainTabChanged,true);
            app.CalTab = uitab(app.MainTabs,'Title','1. Sensor Calibration');
            app.PKTab  = uitab(app.MainTabs,'Title','2. PK Experiment');
            app.AITab  = uitab(app.MainTabs,'Title','3. AI Summary');
            buildCalibration(app,app.CalTab);

            body = uigridlayout(app.PKTab,[1 3],'ColumnWidth',{250,'1x',350}, ...
                'Padding',[10 10 10 10],'ColumnSpacing',10);

            buildLeft(app,body);
            buildCenter(app,body);
            buildRight(app,body);
            buildAI(app,app.AITab);
            applyConfiguration(app);

            app.MainTabs.SelectedTab = app.CalTab;
            app.UIFigure.Visible = 'on';
        end

        % ---------------------------------------------------------- left
        function buildLeft(app,parent)
            left = uigridlayout(parent,[3 1],'RowHeight',{218,225,'1x'}, ...
                'Padding',[0 0 0 0]);

            % controls
            p = uipanel(left,'Title','Experiment Controls','FontWeight','bold');
            g = uigridlayout(p,[5 1],'RowHeight',{30,30,30,30,30},'Padding',[8 8 8 8],'RowSpacing',6);
            app.StartButton = uibutton(g,'Text','▶  Start Data Collection', ...
                'BackgroundColor',[0.80 0.93 0.80],'FontWeight','bold', ...
                'ButtonPushedFcn',createCallbackFcn(app,@StartButtonPushed,true));
            app.StopButton = uibutton(g,'Text','■  Stop', ...
                'BackgroundColor',[0.98 0.82 0.82],'FontWeight','bold','Enable','off', ...
                'ButtonPushedFcn',createCallbackFcn(app,@StopButtonPushed,true));
            app.ResetButton = uibutton(g,'Text','↻  Reset', ...
                'BackgroundColor',[0.88 0.88 0.88],'FontWeight','bold', ...
                'ButtonPushedFcn',createCallbackFcn(app,@ResetButtonPushed,true));
            app.SaveButton = uibutton(g,'Text','⤓  Save Data', ...
                'BackgroundColor',[0.82 0.90 0.98],'FontWeight','bold', ...
                'ButtonPushedFcn',createCallbackFcn(app,@SaveButtonPushed,true));
            app.UploadDataButton = uibutton(g,'Text','Upload Concentration Data (CSV)', ...
                'BackgroundColor',[0.98 0.93 0.80],'FontWeight','bold', ...
                'Tooltip','Load previously collected concentration-vs-time data from a CSV file', ...
                'ButtonPushedFcn',createCallbackFcn(app,@UploadDataButtonPushed,true));

            % settings
            p = uipanel(left,'Title','Experiment Settings','FontWeight','bold');
            g = uigridlayout(p,[5 2],'ColumnWidth',{'1x',95}, ...
                'RowHeight',{28,28,28,28,28},'Padding',[8 8 8 8],'RowSpacing',6);
            uilabel(g,'Text','Sampling Interval (sec)');
            app.RateSpinner = uispinner(g,'Limits',[0.05 3600],'Value',1,'Step',0.5, ...
                'ValueDisplayFormat','%g sec');
            uilabel(g,'Text','Duration (min)');
            app.DurationSpinner = uispinner(g,'Limits',[1 600],'Value',60,'Step',5, ...
                'ValueChangedFcn',createCallbackFcn(app,@DurationChanged,true));
            uilabel(g,'Text','Dosing Type');
            app.DoseTypeDrop = uidropdown(g,'Items',{'Bolus','Infusion'},'Value','Bolus', ...
                'ValueChangedFcn',createCallbackFcn(app,@DoseTypeChanged,true));
            app.DoseLabel = uilabel(g,'Text','Dose Volume (mL)');
            app.DoseVolEdit = uieditfield(g,'numeric','Limits',[0 1000],'Value',10);
            % infusion: dose rate (mL/sec) replaces dose volume (same grid cell)
            app.DoseRateEdit = uieditfield(g,'numeric','Limits',[0 10],'Value',0.0167, ...
                'ValueDisplayFormat','%.4g','Visible','off');
            app.DoseRateEdit.Layout.Row = 4; app.DoseRateEdit.Layout.Column = 2;
            uilabel(g,'Text','Configuration');
            app.ConfigDrop = uidropdown(g, ...
                'Items',{'1-Compartment','2-Compartment','3-Compartment'}, ...
                'ItemsData',[1 2 3],'Value',2, ...
                'ValueChangedFcn',createCallbackFcn(app,@ConfigChanged,true));

            % calibration
            p = uipanel(left,'Title','Conductivity Calibration','FontWeight','bold');
            g = uigridlayout(p,[6 1],'RowHeight',{26,32,16,16,26,26},'Padding',[8 6 8 6],'RowSpacing',3);
            app.DisplayDrop = uidropdown(g, ...
                'Items',{'Show Concentration (% w/v)','Show Voltage (V)'}, ...
                'ItemsData',{'conc','volt'},'Value','conc', ...
                'ValueChangedFcn',createCallbackFcn(app,@DisplayModeChanged,true));
            app.CalEqLabel = uilabel(g,'Text','--','FontSize',10,'WordWrap','on');
            app.CalR2Label = uilabel(g,'Text','--','FontSize',10);
            app.CalRangeLabel = uilabel(g,'Text','--','FontSize',10);
            app.CalViewButton = uibutton(g,'Text','View Calibration Curve', ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalViewButtonPushed,true));
            uibutton(g,'Text','Re-calibrate Sensor (open Calibration tab)', ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalGoToTabPushed,true));
        end

        % -------------------------------------------------------- center
        function buildCenter(app,parent)
            center = uigridlayout(parent,[2 1],'RowHeight',{'1.25x','1x'}, ...
                'Padding',[0 0 0 0]);

            p = uipanel(center,'Title','Concentration vs. Time (Live Data)','FontWeight','bold');
            g = uigridlayout(p,[1 1],'Padding',[6 6 6 6]);
            ax = uiaxes(g);
            app.PlotAxes = ax;
            xlabel(ax,'Time (min)'); ylabel(ax,'Concentration (% w/v)');
            grid(ax,'on'); box(ax,'on'); hold(ax,'on');
            names = {'Tank 1 (Central)','Tank 2 (Peripheral 1)','Tank 3 (Peripheral 2)'};
            app.Lines = gobjects(1,3);
            for k = 1:3
                app.Lines(k) = plot(ax,NaN,NaN,'LineWidth',2, ...
                    'Color',app.TankColors(k,:),'DisplayName',names{k});
            end
            legend(ax,'Location','northeast');
            ax.XLim = [0 app.DurationSpinner.Value]; ax.YLim = [0 1];

            p = uipanel(center,'Title','Experimental Data (Live)','FontWeight','bold');
            g = uigridlayout(p,[1 1],'Padding',[6 6 6 6]);
            app.DataTable = uitable(g,'ColumnName', ...
                {'Time (min)','Tank 1 (% w/v)','Tank 2 (% w/v)','Tank 3 (% w/v)'}, ...
                'Data',zeros(0,4),'RowName',{});
        end

        % --------------------------------------------------------- right
        function buildRight(app,parent)
            right = uigridlayout(parent,[3 1],'RowHeight',{135,'1.2x','1x'}, ...
                'Padding',[0 0 0 0]);

            % sensor readings
            p = uipanel(right,'Title','Current Concentration Readings','FontWeight','bold');
            g = uigridlayout(p,[1 3],'Padding',[6 6 6 6],'ColumnSpacing',6);
            app.TileGrid = g; app.TilePanels = gobjects(1,3);
            ttl = {'Tank 1','Tank 2','Tank 3'};
            sub = {'(Central)','(Peripheral 1)','(Peripheral 2)'};
            app.ValueLabels = gobjects(1,3); app.UnitLabels = gobjects(1,3);
            for k = 1:3
                c = uipanel(g,'BackgroundColor',app.TankTints(k,:));
                app.TilePanels(k) = c;
                cg = uigridlayout(c,[4 1],'RowHeight',{20,16,'1x',16}, ...
                    'Padding',[2 4 2 4],'RowSpacing',0,'BackgroundColor',app.TankTints(k,:));
                uilabel(cg,'Text',ttl{k},'FontWeight','bold','FontSize',14, ...
                    'HorizontalAlignment','center','FontColor',app.TankColors(k,:)*0.8);
                uilabel(cg,'Text',sub{k},'FontSize',10,'HorizontalAlignment','center');
                app.ValueLabels(k) = uilabel(cg,'Text','--','FontSize',26, ...
                    'FontWeight','bold','HorizontalAlignment','center');
                app.UnitLabels(k) = uilabel(cg,'Text','% w/v','FontSize',10,'HorizontalAlignment','center');
            end

            % diagram
            p = uipanel(right,'Title','System Diagram (Current Configuration)','FontWeight','bold');
            g = uigridlayout(p,[1 1],'Padding',[4 4 4 4]);
            app.DiagramAxes = uiaxes(g);

            % notes
            p = uipanel(right,'Title','Notes / Status','FontWeight','bold');
            g = uigridlayout(p,[1 1],'Padding',[6 6 6 6]);
            app.NotesArea = uitextarea(g,'Editable','off','Value',{''});
            logMsg(app,'System initialized.');
        end

        function applyConfiguration(app)
            % Show only the tanks in the selected configuration
            N = app.ConfigDrop.Value;
            app.nTanks = N;
            drawDiagram(app);
            w = {'1x','1x','1x'};
            for k = 1:3
                on = k <= N;
                app.TilePanels(k).Visible = on;
                app.Lines(k).Visible = on;
                if ~on, w{k} = 0; end
            end
            app.TileGrid.ColumnWidth = w;
            legend(app.PlotAxes,app.Lines(1:N),'Location','northeast');
        end

        function drawDiagram(app)
            ax = app.DiagramAxes; cla(ax);
            N = app.ConfigDrop.Value;
            ax.XLim = [0 100]; ax.YLim = [0 52]; axis(ax,'off'); hold(ax,'on');
            xc = [40 64 88]; hw = 6;
            names = {'Tank 1','Tank 2','Tank 3'};
            sub = {'(Central)','(Peripheral 1)','(Peripheral 2)'};
            for k = 1:N
                patch(ax,xc(k)+[-hw hw hw -hw],[14 14 36 36],app.TankTints(k,:), ...
                    'EdgeColor',app.TankColors(k,:)*0.7,'LineWidth',1.5);
                text(ax,xc(k),9,names{k},'HorizontalAlignment','center','FontWeight','bold','FontSize',9);
                text(ax,xc(k),4,sub{k},'HorizontalAlignment','center','FontSize',8);
            end
            % exchange arrows between neighbouring active tanks
            for k = 1:N-1
                x1 = xc(k)+hw; x2 = xc(k+1)-hw;
                quiver(ax,x1,28,x2-x1,0,0,'k','MaxHeadSize',1.5,'LineWidth',1);
                quiver(ax,x2,22,x1-x2,0,0,'k','MaxHeadSize',1.5,'LineWidth',1);
                text(ax,mean([x1 x2]),32,sprintf('k_{%d%d}',k,k+1),'HorizontalAlignment','center','FontSize',8);
                text(ax,mean([x1 x2]),18,sprintf('k_{%d%d}',k+1,k),'HorizontalAlignment','center','FontSize',8);
            end
            % dose input into the central tank
            quiver(ax,xc(1),50,0,-13,0,'Color',[0 0.3 0.8],'MaxHeadSize',1.5,'LineWidth',1.5);
            text(ax,xc(1)+8,47,'Dose Input','FontSize',8,'FontWeight','bold');
            % excretion tank to the LEFT of the central tank
            patch(ax,[4 16 16 4],[14 14 28 28],[0.85 0.85 0.85],'EdgeColor',[0.3 0.3 0.3],'LineWidth',1.5);
            text(ax,10,9,'Excretion','HorizontalAlignment','center','FontWeight','bold','FontSize',9);
            text(ax,10,4,'Reservoir','HorizontalAlignment','center','FontSize',8);
            quiver(ax,xc(1)-hw,25,-(xc(1)-hw-16),0,0,'Color',[0 0.3 0.8],'MaxHeadSize',1.5,'LineWidth',1.5);
            text(ax,25,29,'k_{10}','HorizontalAlignment','center','FontSize',8);
            text(ax,25,20,'Clearance','HorizontalAlignment','center','FontSize',8,'FontWeight','bold');
        end

        % ------------------------------------------------- calibration tab
        function buildCalibration(app,parent)
            g = uigridlayout(parent,[1 2],'ColumnWidth',{410,'1x'}, ...
                'Padding',[10 10 10 10],'ColumnSpacing',10);

            % left: pointer to the user manual (Section 6) instead of the written protocol
            lp = uipanel(g,'Title','Sensor Calibration - User Manual','FontWeight','bold');
            lg = uigridlayout(lp,[4 1],'RowHeight',{24,'1x',34,34},'Padding',[6 6 6 6],'RowSpacing',6);
            uihyperlink(lg,'Text','Open the User Manual (Google Doc)', ...
                'URL','https://docs.google.com/document/d/1EUd5zSosT1GA_JtL54wS2mDpVaZmbYZ2yyqTHJTYbTk/edit?usp=sharing', ...
                'FontSize',13,'FontWeight','bold');
            app.CalProtocolArea = uitextarea(lg,'Editable','off','FontSize',12, ...
                'Value',calibrationInstructions(app));
            app.CalLoadPrevButton = uibutton(lg,'Text','Skip: Load Previous Calibration', ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalLoadPrevPushed,true));
            app.CalTypeEqButton = uibutton(lg,'Text','Skip: Type in a Calibration Equation', ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalTypeEqPushed,true));

            % right: the three parts of the protocol
            app.CalSubTabs = uitabgroup(g);
            app.CalPart1Tab = uitab(app.CalSubTabs,'Title','Part 1: Dilutions (C1V1 = C2V2)');
            app.CalPart2Tab = uitab(app.CalSubTabs,'Title','Part 2: Sensor Measurements');
            app.CalPart3Tab = uitab(app.CalSubTabs,'Title','Part 3: Calibration Curve');
            buildCalPart1(app,app.CalPart1Tab);
            buildCalPart2(app,app.CalPart2Tab);
            buildCalPart3(app,app.CalPart3Tab);
        end

        function lines = calibrationInstructions(~)
            lines = {
                'HOW TO CALIBRATE THE SENSOR'
                ''
                'Open the User Manual using the link above and follow Section 6: Calibrating Sensors.'
                ''
                'Use this app alongside the manual:'
                '1. Part 1 tab: enter the dilution values and press Calculate Dilutions to get the concentration of each cup.'
                '2. Connect the Arduino using the bar at the top of the app (the app reads the TDS sensor on A0).'
                '3. Part 2 tab: following Section 6, place the probe in distilled water (baseline) and then in each cup, and press Take Measurement. Take 3 measurements per sample.'
                '4. Part 3 tab: press Calculate Calibration Curve, check the equation and R^2, then press Use This Calibration.'
                ''
                'To skip the calibration steps, use Skip: Load Previous Calibration or Skip: Type in a Calibration Equation below.'
                };
        end

        function buildCalPart1(app,tab)
            g = uigridlayout(tab,[5 1],'RowHeight',{175,34,150,'1x',36}, ...
                'Padding',[8 8 8 8],'RowSpacing',8);
            p = uipanel(g,'Title','Step 1: enter the dilution values (C1V1 = C2V2)','FontWeight','bold');
            pg = uigridlayout(p,[4 2],'ColumnWidth',{'1x',110},'RowHeight',{28,28,28,28}, ...
                'Padding',[10 8 10 8],'RowSpacing',6);
            chg = createCallbackFcn(app,@CalInputsChanged,true);
            uilabel(pg,'Text','Stock saline concentration, C1 (% w/v)');
            app.CalStockConcEdit = uieditfield(pg,'numeric','Limits',[0 100],'LowerLimitInclusive','off', ...
                'Value',0.9,'ValueDisplayFormat','%.4g','ValueChangedFcn',chg);
            uilabel(pg,'Text','Stock saline volume added to Cup A, V1 (mL)');
            app.CalStockVolEdit = uieditfield(pg,'numeric','Limits',[0 1000],'LowerLimitInclusive','off', ...
                'Value',6,'ValueDisplayFormat','%.4g','ValueChangedFcn',chg);
            uilabel(pg,'Text','Distilled water added to each cup (mL)');
            app.CalWaterVolEdit = uieditfield(pg,'numeric','Limits',[0 1000],'LowerLimitInclusive','off', ...
                'Value',6,'ValueDisplayFormat','%.4g','ValueChangedFcn',chg);
            uilabel(pg,'Text','Volume transferred from cup to cup (mL)');
            app.CalTransferVolEdit = uieditfield(pg,'numeric','Limits',[0 1000],'LowerLimitInclusive','off', ...
                'Value',6,'ValueDisplayFormat','%.4g','ValueChangedFcn',chg);

            uibutton(g,'Text','Calculate Dilutions (C1V1 = C2V2)','FontWeight','bold', ...
                'BackgroundColor',[0.82 0.90 0.98], ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalCalculatePushed,true));

            p = uipanel(g,'Title','Step 2: C1V1 = C2V2 worked out for each cup','FontWeight','bold');
            pg = uigridlayout(p,[1 1],'Padding',[6 6 6 6]);
            app.CalDilutionArea = uitextarea(pg,'Editable','off','FontSize',11, ...
                'Value',{'Enter the values above, then press Calculate Dilutions.'});

            app.CalDilutionTable = uitable(g,'ColumnName', ...
                {'Cup','Volume after mixing (mL)','Conc. (% w/v)','Conc. (mg/mL)','Volume left after transfer/discard (mL)'}, ...
                'ColumnWidth',{50,'auto','auto','auto','auto'},'RowName',{},'Data',cell(0,5));

            uibutton(g,'Text','Dilutions prepared - continue to Part 2: Measurements >>','FontWeight','bold', ...
                'BackgroundColor',[0.80 0.93 0.80], ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalContinue1Pushed,true));
        end

        function buildCalPart2(app,tab)
            g = uigridlayout(tab,[4 1],'RowHeight',{36,50,'1x',36}, ...
                'Padding',[8 8 8 8],'RowSpacing',8);
            cg = uigridlayout(g,[1 4],'ColumnWidth',{60,210,200,140}, ...
                'Padding',[0 0 0 0],'ColumnSpacing',8);
            uilabel(cg,'Text','Sample:','FontWeight','bold');
            app.CalSampleDrop = uidropdown(cg,'Items',app.CalSampleNames,'ItemsData',1:5,'Value',1);
            app.CalTakeButton = uibutton(cg,'Text','Take Measurement (A0)','FontWeight','bold', ...
                'BackgroundColor',[0.80 0.93 0.80], ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalTakePushed,true));
            uibutton(cg,'Text','Clear This Sample', ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalClearSamplePushed,true));
            app.CalStatusLabel = uilabel(g,'WordWrap','on','VerticalAlignment','top', ...
                'Text','Connect the Arduino (top bar), place the probe in the selected sample, then press Take Measurement. Take 3 measurements per sample, starting with distilled water (baseline).');
            app.CalMeasTable = uitable(g,'ColumnName', ...
                {'Sample','Conc. (% w/v)','Conc. (mg/mL)','Trial 1 (V)','Trial 2 (V)','Trial 3 (V)','Mean (V)'}, ...
                'ColumnFormat',{'char','numeric','numeric','numeric','numeric','numeric','numeric'}, ...
                'ColumnEditable',[false false false true true true false], ...
                'ColumnWidth',{170,'auto','auto','auto','auto','auto','auto'}, ...
                'RowName',{},'Data',cell(5,7), ...
                'CellEditCallback',createCallbackFcn(app,@CalMeasEdited,true));
            bg = uigridlayout(g,[1 2],'ColumnWidth',{190,'1x'},'Padding',[0 0 0 0],'ColumnSpacing',8);
            uibutton(bg,'Text','Clear All Measurements', ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalClearAllPushed,true));
            uibutton(bg,'Text','Measurements done - continue to Part 3: Calibration Curve >>','FontWeight','bold', ...
                'BackgroundColor',[0.80 0.93 0.80], ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalContinue2Pushed,true));
        end

        function buildCalPart3(app,tab)
            g = uigridlayout(tab,[4 1],'RowHeight',{36,'1x',120,38}, ...
                'Padding',[8 8 8 8],'RowSpacing',8);
            uibutton(g,'Text','Calculate Calibration Curve (logarithmic regression)','FontWeight','bold', ...
                'BackgroundColor',[0.82 0.90 0.98], ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalCalcCurvePushed,true));
            app.CalAxes = uiaxes(g);
            title(app.CalAxes,'Sensor Voltage vs. Saline Concentration');
            xlabel(app.CalAxes,'Saline concentration (% w/v)'); ylabel(app.CalAxes,'Sensor voltage (V)');
            grid(app.CalAxes,'on'); box(app.CalAxes,'on');
            p = uipanel(g,'Title','Calibration equation','FontWeight','bold');
            pg = uigridlayout(p,[1 1],'Padding',[6 6 6 6]);
            app.CalResultArea = uitextarea(pg,'Editable','off','FontSize',12, ...
                'Value',{'No calibration curve calculated yet.'});
            app.CalAcceptButton = uibutton(g,'Text','Use This Calibration - go to PK Experiment >>','FontWeight','bold', ...
                'BackgroundColor',[0.80 0.93 0.80],'Enable','off', ...
                'ButtonPushedFcn',createCallbackFcn(app,@CalAcceptPushed,true));
        end
    end

    % ======================================================== LOGIC / HELPERS
    methods (Access = private)

        function logMsg(app,msg)
            app.LogLines{end+1,1} = msg;
            app.NotesArea.Value = app.LogLines;
            try, scroll(app.NotesArea,'bottom'); catch, end
        end

        function refreshPorts(app)
            items = {};
            try
                items = cellstr(serialportlist("available"));
                items = items(:);
            catch
            end
            if isempty(items), items = {'No ports found'}; end
            app.PortDrop.Items = items;
        end

        function setConnectedUI(app,tf)
            app.IsConnected = tf;
            if tf
                app.ConnLamp.Color = [0.15 0.70 0.25]; app.ConnLabel.Text = 'Connected';
                app.ConnectButton.Text = 'Disconnect'; app.PortDrop.Enable = 'off';
            else
                app.ConnLamp.Color = [0.85 0.15 0.15]; app.ConnLabel.Text = 'Disconnected';
                app.ConnectButton.Text = 'Connect'; app.PortDrop.Enable = 'on';
            end
        end

        function setRunningUI(app,tf)
            app.Running = tf;
            onoff = {'on','off'}; s = onoff{tf+1};
            app.StartButton.Enable = s;
            app.StopButton.Enable = onoff{2-tf};
            app.ResetButton.Enable = s;   app.SaveButton.Enable = s;
            app.RateSpinner.Enable = s;   app.DurationSpinner.Enable = s;
            app.DoseTypeDrop.Enable = s;  app.DoseVolEdit.Enable = s;  app.DoseRateEdit.Enable = s;
            app.ConfigDrop.Enable = s;    app.ConnectButton.Enable = s;
        end

        function startAcquisition(app)
            app.nTanks = app.ConfigDrop.Value;
            app.T = zeros(0,1); app.C = zeros(0,3); app.Conc = zeros(0,3);
            app.WarnedRange = false;
            app.DataTable.Data = zeros(0,4);
            for k = 1:3, set(app.Lines(k),'XData',NaN,'YData',NaN); end
            app.PlotAxes.XLim = [0 app.DurationSpinner.Value];

            logMsg(app,'Hardware acquisition: dosing is manual (settings are metadata only). Voltage converted to % w/v using the calibration curve.');
            app.T0 = tic;
            period = round(app.RateSpinner.Value*1000)/1000;   % spinner = sampling interval in seconds
            app.Timer = timer('ExecutionMode','fixedRate','Period',period, ...
                'BusyMode','drop','TimerFcn',@(~,~)tick(app));
            setRunningUI(app,true);
            logMsg(app,'Data collection started...');
            start(app.Timer);
        end

        function stopAcquisition(app,msg)
            if nargin < 2, msg = 'Data collection stopped.'; end
            if ~isempty(app.Timer) && isvalid(app.Timer)
                stop(app.Timer); delete(app.Timer);
            end
            app.Timer = [];
            if isvalid(app.UIFigure) && app.Running
                setRunningUI(app,false); logMsg(app,msg);
            end
        end

        function tick(app)
            if ~app.Running, return; end
            try
                [t,c] = hardwareSample(app);
                if isempty(t), return; end
                c(app.nTanks+1:3) = NaN;
                app.T(end+1,1) = t; app.C(end+1,:) = c;
                app.Conc(end+1,:) = voltsToConc(app,c);
                checkCalRange(app,c);
                refreshDisplays(app);
                if t >= app.DurationSpinner.Value
                    stopAcquisition(app,'Experiment complete.');
                end
            catch ME
                stopAcquisition(app,['Error: ' ME.message]);
            end
        end

        function [t,c] = hardwareSample(app)
            % Read each enabled sensor in sequence; time is PC elapsed time.
            c = NaN(1,3);
            pins = {'A0','A1','A2'};
            for k = 1:app.nTanks
                c(k) = readVoltage(app.Arduino,pins{k});
            end
            t = toc(app.T0)/60;
        end

        function fit = fitStandardCurve(~,calConc,calVolt)
            % Logarithmic regression:  V = slope*ln(C) + intercept   (C in % w/v)
            calConc = calConc(:); calVolt = calVolt(:);
            good = isfinite(calConc) & isfinite(calVolt);
            calConc = calConc(good); calVolt = calVolt(good);
            uc = unique(calConc);
            mv = zeros(size(uc));
            for k = 1:length(uc)
                mv(k) = mean(calVolt(calConc == uc(k)));
            end
            % Exclude zero concentration because log(0) is undefined
            valid = uc > 0;
            if nnz(valid) < 2
                error('At least two cups with measurements are needed to fit the calibration curve.');
            end
            x = log(uc(valid)); y = mv(valid);
            pf = polyfit(x,y,1);
            if pf(1) <= 0
                error('Voltage should increase with concentration. Check the measurements (fitted slope = %.3f).',pf(1));
            end
            yfit = polyval(pf,x);
            ssTot = sum((y-mean(y)).^2);
            if ssTot > 0, r2 = 1 - sum((y-yfit).^2)/ssTot; else, r2 = NaN; end
            fit = struct('Slope',pf(1),'Intercept',pf(2),'R2',r2, ...
                'Concs',uc(valid),'MeanV',y, ...
                'RepConc',calConc(calConc>0),'RepVolt',calVolt(calConc>0));
        end

        function applyCalibrationFit(app,fit,source)
            % Make a fitted equation the active calibration for the PK experiment
            app.CalSlope = fit.Slope; app.CalIntercept = fit.Intercept; app.CalR2 = fit.R2;
            app.CalConcs = fit.Concs; app.CalMeanV = fit.MeanV;
            app.CalRepConc = fit.RepConc; app.CalRepVolt = fit.RepVolt;
            app.IsCalibrated = true;
            updateCalibrationLabels(app);
            fprintf('Calibration equation:\n');
            fprintf('Voltage = %.6f * ln(Concentration) + %.6f\n',app.CalSlope,app.CalIntercept);
            if isnan(app.CalR2), r2txt = 'R^2 not available';
            else, r2txt = sprintf('R^2 = %.4f',app.CalR2); end
            logMsg(app,sprintf('Calibration applied (%s): V = %.4f ln(C) + %.4f (%s), C in %% w/v.', ...
                source,app.CalSlope,app.CalIntercept,r2txt));
        end

        function updateCalibrationLabels(app)
            if app.IsCalibrated
                app.CalEqLabel.Text = sprintf('V = %.4f * ln(C) + %.4f',app.CalSlope,app.CalIntercept);
                if isnan(app.CalR2)
                    app.CalR2Label.Text = 'R^2 not available (typed equation)';
                else
                    app.CalR2Label.Text = sprintf('R^2 = %.4f  (C in %% w/v)',app.CalR2);
                end
                app.CalRangeLabel.Text = sprintf('Range: %.4g - %.4g %% w/v',min(app.CalConcs),max(app.CalConcs));
                app.CalStateLabel.Text = sprintf('Calibration: OK   V = %.4f ln(C) + %.4f',app.CalSlope,app.CalIntercept);
                app.CalStateLabel.FontColor = [0.05 0.50 0.15];
            else
                app.CalEqLabel.Text = 'Not calibrated'; app.CalR2Label.Text = '--'; app.CalRangeLabel.Text = '--';
                app.CalStateLabel.Text = 'Calibration: NOT CALIBRATED';
                app.CalStateLabel.FontColor = [0.75 0.10 0.10];
            end
        end

        function p = calibrationFilePath(~)
            p = fullfile(fileparts(mfilename('fullpath')),'PKTankCalibration.mat');
        end

        function refreshCalTable(app)
            % Redraw the measurement table from the stored measurements
            pct = [0; app.CalCupPct(:)];
            D = cell(5,7);
            for i = 1:5
                D{i,1} = app.CalSampleNames{i};
                if isnan(pct(i)), D{i,2} = []; D{i,3} = [];
                else, D{i,2} = pct(i); D{i,3} = pct(i)*10; end
                for j = 1:3
                    if isnan(app.CalMeas(i,j)), D{i,3+j} = [];
                    else, D{i,3+j} = app.CalMeas(i,j); end
                end
                m = mean(app.CalMeas(i,:),'omitnan');
                if isnan(m), D{i,7} = []; else, D{i,7} = m; end
            end
            app.CalMeasTable.Data = D;
        end

        function conc = voltsToConc(app,v)
            % Inverse calibration: C = exp((V - intercept)/slope).
            % Below the lowest standard's voltage (Cup D) the reading is under the
            % calibrated range and is reported as 0 (blank).
            conc = exp((v - app.CalIntercept)./app.CalSlope);
            conc(v < min(app.CalMeanV)) = 0;
        end

        function checkCalRange(app,v)
            % One-time warning if readings leave the calibrated range
            if app.WarnedRange, return; end
            if any(v > max(app.CalMeanV)*1.05,'all')
                app.WarnedRange = true;
                logMsg(app,sprintf(['Warning: voltage above the highest standard ' ...
                    '(%.2f %% w/v). Concentration is extrapolated.'],max(app.CalConcs)));
            end
        end

        function applyDisplayMode(app)
            % Switch plot, tiles and axis label between concentration / voltage
            showConc = strcmp(app.DisplayDrop.Value,'conc');
            if showConc
                ylabel(app.PlotAxes,'Concentration (% w/v)');
                app.PlotAxes.Parent.Parent.Title = 'Concentration vs. Time (Live Data)';
                u = '% w/v';
            else
                ylabel(app.PlotAxes,'Sensor voltage (V)');
                app.PlotAxes.Parent.Parent.Title = 'Sensor Voltage vs. Time (Live Data)';
                u = 'V';
            end
            for k = 1:3, app.UnitLabels(k).Text = u; end
            if isempty(app.T)
                app.PlotAxes.YLim = [0 1];
                for k = 1:3, app.ValueLabels(k).Text = '--'; end
            else
                refreshDisplays(app);
            end
        end


        function refreshDisplays(app)
            showConc = strcmp(app.DisplayDrop.Value,'conc');
            if showConc, Y = app.Conc; fmt = '%.3f'; ymin = 0.1;
            else,        Y = app.C;    fmt = '%.2f'; ymin = 0.5; end
            for k = 1:3
                set(app.Lines(k),'XData',app.T,'YData',Y(:,k));
            end
            ymax = max(ymin, 1.1*max(Y(:),[],'omitnan'));
            app.PlotAxes.YLim = [0 ymax];
            app.DataTable.Data = [app.T app.Conc];
            try, scroll(app.DataTable,'bottom'); catch, end
            last = Y(end,:);
            for k = 1:3
                if isnan(last(k)), app.ValueLabels(k).Text = '--';
                else, app.ValueLabels(k).Text = sprintf(fmt,last(k)); end
            end
            if mod(numel(app.T),10) == 0
                lc = app.Conc(end,:); lv = app.C(end,:);
                logMsg(app,sprintf(['t = %.1f min: Tank1 = %.3f, Tank2 = %.3f, Tank3 = %.3f %% w/v ' ...
                    '(%.3f, %.3f, %.3f V)'],app.T(end),lc(1),lc(2),lc(3),lv(1),lv(2),lv(3)));
            end
            drawnow limitrate
        end
    end

    % ============================================================ CALLBACKS
    methods (Access = private)

        function startupFcn(app)
            refreshPorts(app);
            updateCalibrationLabels(app);
            refreshCalTable(app);
            logMsg(app,'Start on tab 1: complete the sensor calibration (or load a previous calibration), then use tab 2.');
            refreshAIReport(app);
        end

        function DisplayModeChanged(app,~)
            applyDisplayMode(app);
        end

        function CalViewButtonPushed(app,~)
            if ~app.IsCalibrated
                uialert(app.UIFigure,'No calibration is loaded yet.','Not calibrated'); return
            end
            f = uifigure('Name','Calibration Curve','Position',[200 150 640 440]);
            ax = uiaxes(f,'Position',[40 40 570 380]);
            hold(ax,'on'); grid(ax,'on'); box(ax,'on');
            if isnan(app.CalR2)
                fitName = sprintf('V = %.4f ln(C) + %.4f (typed equation)',app.CalSlope,app.CalIntercept);
                plot(ax,app.CalConcs,app.CalMeanV,'ks','MarkerFaceColor',app.TankColors(1,:), ...
                    'MarkerSize',8,'DisplayName','Calibrated range limits');
            else
                fitName = sprintf('V = %.4f ln(C) + %.4f (R^2 = %.4f)',app.CalSlope,app.CalIntercept,app.CalR2);
                plot(ax,app.CalRepConc,app.CalRepVolt,'o','Color',[0.5 0.5 0.5], ...
                    'DisplayName','Individual measurements');
                plot(ax,app.CalConcs,app.CalMeanV,'ks','MarkerFaceColor',app.TankColors(1,:), ...
                    'MarkerSize',8,'DisplayName','Average per cup');
            end
            cx = linspace(min(app.CalConcs)*0.8,max(app.CalConcs)*1.1,200);
            plot(ax,cx,app.CalSlope*log(cx)+app.CalIntercept,'-','LineWidth',2, ...
                'Color',app.TankColors(2,:),'DisplayName', ...
                fitName);
            xlabel(ax,'Saline concentration (% w/v)'); ylabel(ax,'Voltage (V)');
            title(ax,'Calibration Curve'); legend(ax,'Location','southeast');
        end

        function ConnectButtonPushed(app,~)
            if app.IsConnected
                app.Arduino = [];  % release MATLAB support-package connection
                setConnectedUI(app,false);
                logMsg(app,'Disconnected.');
                return
            end
            sel = app.PortDrop.Value;
            d = [];
            try
                if strcmp(sel,'No ports found')
                    error('No Arduino serial port was found. Plug in the Arduino, then open the port list again.');
                end
                d = uiprogressdlg(app.UIFigure,'Title','Connecting', ...
                    'Message',['Connecting to Uno on ' sel ' ...'], ...
                    'Indeterminate','on');
                app.Arduino = arduino(sel,'Uno');
                logMsg(app,['Arduino Uno connected on ' sel '.']);
                if ~isempty(d), close(d); end
                setConnectedUI(app,true);
            catch ME
                if ~isempty(d), try, close(d); catch, end, end
                app.Arduino = [];
                uialert(app.UIFigure,ME.message,'Connection error');
                logMsg(app,['Connection failed: ' ME.message]);
            end
        end

        function StartButtonPushed(app,~)
            if ~app.IsConnected
                uialert(app.UIFigure,'Connect to the Arduino first.','Not connected');
                return
            end
            if ~app.IsCalibrated
                uialert(app.UIFigure,'Calibrate the sensor first (tab 1), or load a previous calibration.','Not calibrated');
                return
            end
            if ~isempty(app.T)
                sel = uiconfirm(app.UIFigure,'Starting will discard the current data. Continue?', ...
                    'Overwrite data','Options',{'Continue','Cancel'},'DefaultOption',2,'CancelOption',2);
                if strcmp(sel,'Cancel'), return; end
            end
            startAcquisition(app);
        end

        function StopButtonPushed(app,~)
            stopAcquisition(app);
        end

        function ResetButtonPushed(app,~)
            app.T = zeros(0,1); app.C = zeros(0,3); app.Conc = zeros(0,3);
            for k = 1:3
                set(app.Lines(k),'XData',NaN,'YData',NaN);
                app.ValueLabels(k).Text = '--';
            end
            app.PlotAxes.YLim = [0 1];
            app.DataTable.Data = zeros(0,4);
            logMsg(app,'Data cleared.');
        end

        function SaveButtonPushed(app,~)
            if isempty(app.T)
                uialert(app.UIFigure,'There is no data to save yet.','No data'); return
            end
            stamp = char(datetime('now','Format','yyyyMMdd_HHmmss'));
            [f,p] = uiputfile({'*.csv','CSV (*.csv)';'*.xlsx','Excel (*.xlsx)'; ...
                '*.mat','MATLAB (*.mat)'},'Save experiment data',['PK_' stamp '.csv']);
            if isequal(f,0), return; end
            tbl = table(app.T,app.C(:,1),app.C(:,2),app.C(:,3), ...
                app.Conc(:,1),app.Conc(:,2),app.Conc(:,3), ...
                'VariableNames',{'Time_min','Tank1_V','Tank2_V','Tank3_V', ...
                'Tank1_pctWV','Tank2_pctWV','Tank3_pctWV'});
            [~,~,ext] = fileparts(f);
            if strcmpi(ext,'.mat')
                meta = struct('DoseType',app.DoseTypeDrop.Value,'DoseVolume_mL',app.DoseVolEdit.Value,'DoseRate_mL_per_sec',app.DoseRateEdit.Value, ...
                    'Configuration',app.ConfigDrop.Value,'SamplingInterval_sec',app.RateSpinner.Value,'SamplingRate_Hz',1/app.RateSpinner.Value, ...
                    'MeasurementUnits','V and % w/v (calibrated)', ...
                    'CalSlope',app.CalSlope,'CalIntercept',app.CalIntercept,'CalR2',app.CalR2); %#ok<NASGU>
                save(fullfile(p,f),'tbl','meta');
            else
                writetable(tbl,fullfile(p,f));
            end
            logMsg(app,['Saved ' f]);
        end

        function ConfigChanged(app,~)
            applyConfiguration(app);
            for k = 1:3, app.ValueLabels(k).Text = '--'; end
            logMsg(app,sprintf('Configuration: %s (%d tank(s) + excretion).', ...
                sprintf('%d-Compartment',app.ConfigDrop.Value),app.ConfigDrop.Value));
        end

        function DoseTypeChanged(app,~)
            isInf = strcmp(app.DoseTypeDrop.Value,'Infusion');
            if isInf
                app.DoseLabel.Text = 'Dose Rate (mL/sec)';
            else
                app.DoseLabel.Text = 'Dose Volume (mL)';
            end
            app.DoseVolEdit.Visible = ~isInf;
            app.DoseRateEdit.Visible = isInf;
        end

        function DurationChanged(app,~)
            app.PlotAxes.XLim = [0 app.DurationSpinner.Value];
        end

        % ------------------------------------------------- AI summary tab
        function buildAI(app,parent)
            g = uigridlayout(parent,[1 2],'ColumnWidth',{360,'1x'}, ...
                'Padding',[10 10 10 10],'ColumnSpacing',10);
            lp = uipanel(g,'Title','Share Results with an AI','FontWeight','bold');
            lg = uigridlayout(lp,[9 1],'RowHeight',{74,20,30,'1x',30,34,34,34,44}, ...
                'Padding',[8 8 8 8],'RowSpacing',6);
            uilabel(lg,'WordWrap','on','VerticalAlignment','top', ...
                'Text',['Builds a plain-text report (settings, calibration, summary and data) ' ...
                'that you can paste into any AI chat, such as Claude, ChatGPT or Gemini. ' ...
                'No account or API key is needed.']);
            uilabel(lg,'Text','Question for the AI:','FontWeight','bold');
            items = {'Summarize the results','Estimate elimination rate constant and half-life', ...
                'Estimate transfer rate constants','Check data quality and calibration', ...
                'Suggest experiment improvements','Draft a lab-report results paragraph', ...
                'Custom (type below)'};
            qs = {'Summarize these results for each tank and point out anything unusual.', ...
                ['Estimate the elimination rate constant (k10) and half-life for the central tank ' ...
                'from the terminal decline. Show the log-linear fit you used.'], ...
                ['Fit a compartment model to this data and estimate the transfer rate constants ' ...
                '(k12, k21, k23, k32 as applicable) and k10. Give the model equations and say how well it fits.'], ...
                ['Review the calibration and the data for problems: noise, saturation, values outside ' ...
                'the calibrated range, drift, or unusual jumps.'], ...
                'Suggest changes that would make the next experiment more accurate or informative.', ...
                'Write a short results paragraph, suitable for a lab report, describing what this experiment shows.', ...
                ''};
            app.AIPresetDrop = uidropdown(lg,'Items',items,'ItemsData',qs,'Value',qs{1}, ...
                'ValueChangedFcn',createCallbackFcn(app,@AIPresetChanged,true));
            app.AIQuestionArea = uitextarea(lg,'Value',qs(1), ...
                'ValueChangedFcn',createCallbackFcn(app,@AIRefreshPushed,true));
            sg = uigridlayout(lg,[1 2],'ColumnWidth',{'1x',80},'Padding',[0 0 0 0]);
            uilabel(sg,'Text','Max data rows in report:');
            app.AIRowsSpinner = uispinner(sg,'Limits',[10 5000],'Value',200,'Step',50, ...
                'RoundFractionalValues','on', ...
                'ValueChangedFcn',createCallbackFcn(app,@AIRefreshPushed,true));
            app.AIRefreshButton = uibutton(lg,'Text','Refresh Report', ...
                'ButtonPushedFcn',createCallbackFcn(app,@AIRefreshPushed,true));
            app.AICopyButton = uibutton(lg,'Text','Copy to Clipboard', ...
                'BackgroundColor',[0.80 0.93 0.80],'FontWeight','bold', ...
                'ButtonPushedFcn',createCallbackFcn(app,@AICopyPushed,true));
            app.AISaveButton = uibutton(lg,'Text','Save as .md / .txt', ...
                'ButtonPushedFcn',createCallbackFcn(app,@AISavePushed,true));
            app.AIStatusLabel = uilabel(lg,'Text','','WordWrap','on','VerticalAlignment','top', ...
                'FontColor',[0.10 0.45 0.15]);
            pp = uipanel(g,'Title','Report preview (you can edit it before copying)','FontWeight','bold');
            pg = uigridlayout(pp,[1 1],'Padding',[6 6 6 6]);
            app.AIPreviewArea = uitextarea(pg,'FontName','Courier New','FontSize',11,'Value',{''});
        end
        function refreshAIReport(app)
            s = struct('N',app.ConfigDrop.Value,'T',app.T,'C',app.C,'Conc',app.Conc, ...
                'IsCal',app.IsCalibrated,'Slope',app.CalSlope,'Intercept',app.CalIntercept, ...
                'R2',app.CalR2,'CalConcs',app.CalConcs,'CalMeanV',app.CalMeanV, ...
                'DoseType',app.DoseTypeDrop.Value,'DoseVol',app.DoseVolEdit.Value, ...
                'DoseRate',app.DoseRateEdit.Value,'Rate',app.RateSpinner.Value, ...
                'Duration',app.DurationSpinner.Value,'MaxRows',app.AIRowsSpinner.Value, ...
                'Question',strjoin(string(app.AIQuestionArea.Value),newline));
            try
                rpt = PKTankApp_final.makeAIReport(s);
            catch ME
                rpt = ['Could not build the report: ' ME.message];
            end
            app.AIPreviewArea.Value = cellstr(splitlines(string(rpt)));
            app.AIStatusLabel.Text = ['Report updated at ' char(datetime('now','Format','HH:mm:ss')) '.'];
        end
        function AIPresetChanged(app,~)
            v = app.AIPresetDrop.Value;
            if ~isempty(v), app.AIQuestionArea.Value = {v}; end
            refreshAIReport(app);
        end
        function AIRefreshPushed(app,~)
            refreshAIReport(app);
        end
        function AICopyPushed(app,~)
            rpt = strjoin(string(app.AIPreviewArea.Value),newline);
            clipboard('copy',char(rpt));
            app.AIStatusLabel.Text = sprintf('Copied %d characters at %s. Paste them into your AI chat.', ...
                strlength(rpt),char(datetime('now','Format','HH:mm:ss')));
        end
        function AISavePushed(app,~)
            stamp = char(datetime('now','Format','yyyyMMdd_HHmmss'));
            [f,pth] = uiputfile({'*.md','Markdown (*.md)';'*.txt','Text (*.txt)'}, ...
                'Save AI report',['PK_AI_report_' stamp '.md']);
            if isequal(f,0), return; end
            fid = fopen(fullfile(pth,f),'w','n','UTF-8');
            if fid < 0
                uialert(app.UIFigure,'The file could not be written.','Save error'); return
            end
            fprintf(fid,'%s',strjoin(string(app.AIPreviewArea.Value),newline));
            fclose(fid);
            logMsg(app,['Saved ' f]);
        end
        % ---------------------------------------------- calibration callbacks
        function MainTabChanged(app,event)
            if event.NewValue == app.AITab
                refreshAIReport(app);
                return
            end
            % The PK Experiment tab is locked until a calibration exists
            if event.NewValue == app.PKTab && ~app.IsCalibrated
                app.MainTabs.SelectedTab = app.CalTab;
                uialert(app.UIFigure,['Complete the sensor calibration first (Parts 1-3), ' ...
                    'or use Skip: Load Previous Calibration.'],'Calibration required');
            end
        end

        function CalGoToTabPushed(app,~)
            app.MainTabs.SelectedTab = app.CalTab;
        end

        function CalInputsChanged(app,~)
            app.CalDilReady = false; app.CalCupPct = NaN(4,1); app.CalPendingFit = [];
            app.CalAcceptButton.Enable = 'off';
            app.CalDilutionArea.Value = {'Inputs changed - press Calculate Dilutions.'};
            app.CalDilutionTable.Data = cell(0,5);
            refreshCalTable(app);
        end

        function CalCalculatePushed(app,~)
            % C1V1 = C2V2 for Cup A, then 1:2 style serial dilution A->B->C->D
            C1 = app.CalStockConcEdit.Value; V1 = app.CalStockVolEdit.Value;
            Vw = app.CalWaterVolEdit.Value;  Vt = app.CalTransferVolEdit.Value;
            if any([C1 V1 Vw Vt] <= 0)
                uialert(app.UIFigure,'All dilution values must be greater than zero.','Check values'); return
            end
            VA = V1 + Vw;
            if Vt > VA
                uialert(app.UIFigure,'The transfer volume cannot be larger than the volume in Cup A (V1 + water).','Check values'); return
            end
            names = 'ABCD';
            conc = zeros(4,1); vtot = zeros(4,1); remain = zeros(4,1);
            txt = cell(6,1);
            vtot(1) = VA; conc(1) = C1*V1/VA; remain(1) = VA - Vt;
            txt{1} = sprintf('Cup A:  C1V1 = C2V2  ->  (%.5g %%)(%.5g mL) = C2 (%.5g mL)  ->  C2 = %.5g %%',C1,V1,VA,conc(1));
            for k = 2:4
                vtot(k) = Vt + Vw;
                conc(k) = conc(k-1)*Vt/vtot(k);
                remain(k) = vtot(k) - Vt;
                txt{k} = sprintf('Cup %s:  (%.5g %%)(%.5g mL) = C2 (%.5g mL)  ->  C2 = %.5g %%',names(k),conc(k-1),Vt,vtot(k),conc(k));
            end
            txt{5} = sprintf('After mixing Cup D, discard %.5g mL from it (final volumes in the table).',Vt);
            txt{6} = sprintf('Reminder: 1 %% w/v = 10 mg/mL, so the %.5g %% stock is %.5g mg/mL.',C1,C1*10);
            app.CalDilutionArea.Value = txt;
            D = cell(4,5);
            for k = 1:4
                D(k,:) = {names(k),vtot(k),conc(k),conc(k)*10,remain(k)};
            end
            app.CalDilutionTable.Data = D;
            app.CalCupPct = conc; app.CalDilReady = true;
            app.CalPendingFit = []; app.CalAcceptButton.Enable = 'off';
            refreshCalTable(app);
        end

        function CalContinue1Pushed(app,~)
            if ~app.CalDilReady
                uialert(app.UIFigure,'Press Calculate Dilutions first so the cup concentrations are known.','Dilutions not calculated');
                return
            end
            refreshCalTable(app);
            app.CalSubTabs.SelectedTab = app.CalPart2Tab;
        end

        function CalTakePushed(app,~)
            if app.Running
                uialert(app.UIFigure,'Stop the data collection before calibrating.','Experiment running'); return
            end
            if ~app.CalDilReady
                uialert(app.UIFigure,'Calculate the dilutions in Part 1 first.','Dilutions not calculated');
                app.CalSubTabs.SelectedTab = app.CalPart1Tab; return
            end
            if ~app.IsConnected
                uialert(app.UIFigure,'Connect to the Arduino (top bar) first.','Not connected'); return
            end
            r = app.CalSampleDrop.Value;
            slot = find(isnan(app.CalMeas(r,:)),1);
            if isempty(slot)
                uialert(app.UIFigure,'Three measurements are already recorded for this sample. Press Clear This Sample to redo it, or edit a value in the table.','Sample complete');
                return
            end
            app.CalTakeButton.Enable = 'off';
            try
                n = 20; v = zeros(n,1);
                for k = 1:n
                    v(k) = readVoltage(app.Arduino,'A0'); pause(0.05);
                end
                app.CalMeas(r,slot) = mean(v);
                app.CalPendingFit = []; app.CalAcceptButton.Enable = 'off';
                msg = sprintf('%s, trial %d: %.4f V  (mean of %d reads, SD %.4f V).',app.CalSampleNames{r},slot,mean(v),n,std(v));
                if slot == 3
                    if r == 1
                        msg = [msg sprintf('  Baseline = %.4f V.',mean(app.CalMeas(1,:)))];
                    end
                    if r < 5
                        app.CalSampleDrop.Value = r + 1;
                        msg = [msg sprintf('  Rinse the probe with distilled water, then place it in %s.',app.CalSampleNames{r+1})];
                    else
                        msg = [msg '  All samples measured - continue to Part 3.'];
                    end
                end
                app.CalStatusLabel.Text = msg;
                logMsg(app,['Calibration: ' msg]);
            catch ME
                uialert(app.UIFigure,ME.message,'Measurement error');
            end
            app.CalTakeButton.Enable = 'on';
            refreshCalTable(app);
        end

        function CalMeasEdited(app,event)
            r = event.Indices(1); c = event.Indices(2);
            if c >= 4 && c <= 6
                v = event.NewData;
                if ischar(v) || isstring(v), v = str2double(v); end
                if isnumeric(v) && isscalar(v) && isfinite(v) && v >= 0 && v <= 5
                    app.CalMeas(r,c-3) = v;
                else
                    app.CalMeas(r,c-3) = NaN;
                    if ~isempty(v) && ~(isscalar(v) && isnan(v))
                        uialert(app.UIFigure,'Enter a voltage between 0 and 5 V.','Invalid value');
                    end
                end
                app.CalPendingFit = []; app.CalAcceptButton.Enable = 'off';
            end
            refreshCalTable(app);
        end

        function CalClearSamplePushed(app,~)
            app.CalMeas(app.CalSampleDrop.Value,:) = NaN;
            app.CalPendingFit = []; app.CalAcceptButton.Enable = 'off';
            refreshCalTable(app);
        end

        function CalClearAllPushed(app,~)
            sel = uiconfirm(app.UIFigure,'Clear all calibration measurements?','Clear measurements', ...
                'Options',{'Clear','Cancel'},'DefaultOption',2,'CancelOption',2);
            if strcmp(sel,'Cancel'), return; end
            app.CalMeas = NaN(5,3);
            app.CalPendingFit = []; app.CalAcceptButton.Enable = 'off';
            app.CalSampleDrop.Value = 1;
            refreshCalTable(app);
        end

        function CalContinue2Pushed(app,~)
            app.CalSubTabs.SelectedTab = app.CalPart3Tab;
        end

        function CalCalcCurvePushed(app,~)
            if ~app.CalDilReady
                uialert(app.UIFigure,'Calculate the dilutions in Part 1 first.','Dilutions not calculated'); return
            end
            conc = [0; app.CalCupPct(:)];
            calConc = []; calVolt = [];
            for i = 1:5
                for j = 1:3
                    if ~isnan(app.CalMeas(i,j))
                        calConc(end+1,1) = conc(i); calVolt(end+1,1) = app.CalMeas(i,j); %#ok<AGROW>
                    end
                end
            end
            try
                fit = fitStandardCurve(app,calConc,calVolt);
            catch ME
                uialert(app.UIFigure,ME.message,'Cannot fit calibration'); return
            end
            app.CalPendingFit = fit;
            ax = app.CalAxes; cla(ax); hold(ax,'on');
            plot(ax,fit.RepConc,fit.RepVolt,'o','Color',[0.5 0.5 0.5],'MarkerSize',7, ...
                'DisplayName','Individual measurements');
            plot(ax,fit.Concs,fit.MeanV,'s','MarkerFaceColor',app.TankColors(1,:),'MarkerEdgeColor','k', ...
                'MarkerSize',9,'LineStyle','none','DisplayName','Average per cup');
            cx = linspace(min(fit.Concs)*0.7,max(fit.Concs)*1.1,200);
            plot(ax,cx,fit.Slope*log(cx)+fit.Intercept,'-','LineWidth',2,'Color',app.TankColors(2,:), ...
                'DisplayName','Logarithmic fit');
            xlabel(ax,'Saline concentration (% w/v)'); ylabel(ax,'Sensor voltage (V)');
            title(ax,'Sensor Voltage vs. Saline Concentration');
            legend(ax,'Location','southeast'); grid(ax,'on'); box(ax,'on');
            res = {'Logarithmic regression of the average voltage per cup:'; ...
                sprintf('     Voltage (V) = %.4f * ln(C) + %.4f',fit.Slope,fit.Intercept); ...
                sprintf('     Concentration (%% w/v) = exp((V - %.4f) / %.4f)',fit.Intercept,fit.Slope); ...
                sprintf('     R^2 = %.4f   (%d cups used, C in %% w/v)',fit.R2,numel(fit.Concs))};
            base = mean(app.CalMeas(1,:),'omitnan');
            if ~isnan(base), res{end+1,1} = sprintf('Baseline (distilled water): %.4f V',base); end
            if fit.R2 < 0.95, res{end+1,1} = 'Low R^2 - consider repeating the measurements.'; end
            app.CalResultArea.Value = res;
            app.CalAcceptButton.Enable = 'on';
        end

        function CalAcceptPushed(app,~)
            if app.Running
                uialert(app.UIFigure,'Stop the data collection before changing the calibration.','Experiment running'); return
            end
            if isempty(app.CalPendingFit), return; end
            fit = app.CalPendingFit; savedOn = datetime('now');
            meas = app.CalMeas; cupPct = app.CalCupPct; %#ok<NASGU>
            applyCalibrationFit(app,fit,'new calibration');
            try
                save(calibrationFilePath(app),'fit','savedOn','meas','cupPct');
                logMsg(app,'Calibration saved for next time (PKTankCalibration.mat).');
            catch ME
                logMsg(app,['Could not save the calibration file: ' ME.message]);
            end
            app.MainTabs.SelectedTab = app.PKTab;
        end

        function CalLoadPrevPushed(app,~)
            if app.Running
                uialert(app.UIFigure,'Stop the data collection before changing the calibration.','Experiment running'); return
            end
            fit = []; src = '';
            file = calibrationFilePath(app);
            if isfile(file)
                try
                    S = load(file,'fit','savedOn'); fit = S.fit;
                    src = ['calibration saved on ' char(S.savedOn)];
                catch
                    fit = [];
                end
            end
            if isempty(fit)
                fit = fitStandardCurve(app,app.PrevCalConcData,app.PrevCalVoltData);
                src = 'earlier standard-curve data (no saved calibration found)';
            end
            msg = sprintf('Use the %s?\n\nV = %.4f * ln(C) + %.4f\nR^2 = %.4f   (C in %% w/v)',src,fit.Slope,fit.Intercept,fit.R2);
            sel = uiconfirm(app.UIFigure,msg,'Load previous calibration', ...
                'Options',{'Use it','Cancel'},'DefaultOption',1,'CancelOption',2);
            if strcmp(sel,'Cancel'), return; end
            applyCalibrationFit(app,fit,'previous calibration');
            app.MainTabs.SelectedTab = app.PKTab;
        end

        function UploadDataButtonPushed(app,~)
            % Load previously collected concentration data (CSV) into the PK Experiment tab
            if app.Running
                uialert(app.UIFigure,'Stop the data collection before uploading data.','Experiment running'); return
            end
            [f,p] = uigetfile({'*.csv','CSV files (*.csv)'},'Select previously collected concentration data (CSV)');
            try, figure(app.UIFigure); catch, end
            if isequal(f,0), return; end
            if ~isempty(app.T)
                sel = uiconfirm(app.UIFigure,'Uploading will replace the data currently shown. Continue?', ...
                    'Replace data','Options',{'Continue','Cancel'},'DefaultOption',2,'CancelOption',2);
                if strcmp(sel,'Cancel'), return; end
            end
            try
                tbl = readtable(fullfile(p,f),'VariableNamingRule','preserve');
                [t,conc,volt,nT,used] = parseUploadedData(app,tbl);
            catch ME
                uialert(app.UIFigure,ME.message,'Could not load the CSV');
                logMsg(app,['Upload failed: ' ME.message]);
                return
            end
            app.T = t(:); app.Conc = conc; app.C = volt;
            app.ConfigDrop.Value = nT; applyConfiguration(app);
            app.PlotAxes.XLim = [0 max(app.DurationSpinner.Value,ceil(max(t)))];
            if all(isnan(volt),'all'), app.DisplayDrop.Value = 'conc'; end
            applyDisplayMode(app);
            logMsg(app,sprintf('Uploaded %s: %d samples, %.2f min, %d tank(s). Columns used: %s.', ...
                f,numel(t),max(t)-min(t),nT,used));
        end

        function [t,conc,volt,nT,used] = parseUploadedData(app,tbl)
            % Find the time column and up to three concentration columns in an uploaded table.
            % Time is assumed to be in minutes unless its header says seconds or hours.
            names = lower(string(tbl.Properties.VariableNames));
            isNum = varfun(@isnumeric,tbl,'OutputFormat','uniform');
            if nnz(isNum) < 2
                error('The CSV needs a time column plus at least one numeric concentration column.');
            end
            tIdx = find(isNum & contains(names,'time'),1);
            if isempty(tIdx), tIdx = find(isNum,1); end
            tn = names(tIdx); tScale = 1;
            if contains(tn,'sec') || endsWith(tn,'_s') || contains(tn,'(s)')
                tScale = 1/60;
            elseif contains(tn,'hour') || contains(tn,'hr') || contains(tn,'(h)')
                tScale = 60;
            end
            rest = isNum; rest(tIdx) = false;
            isVolt = rest & (contains(names,'volt') | endsWith(names,'_v') | contains(names,'(v)'));
            isConc = rest & ~isVolt;
            pref = isConc & (contains(names,'pctwv') | contains(names,'conc') | contains(names,'w/v') | contains(names,'%'));
            if any(pref), isConc = pref; end
            cIdx = find(isConc); cIdx = cIdx(1:min(3,numel(cIdx)));
            vIdx = find(isVolt); vIdx = vIdx(1:min(3,numel(vIdx)));
            t = double(tbl{:,tIdx})*tScale;
            n = numel(t);
            conc = NaN(n,3); volt = NaN(n,3);
            if ~isempty(vIdx), volt(:,1:numel(vIdx)) = double(tbl{:,vIdx}); end
            if ~isempty(cIdx)
                conc(:,1:numel(cIdx)) = double(tbl{:,cIdx});
                nT = numel(cIdx); used = strjoin(string(tbl.Properties.VariableNames([tIdx cIdx])),', ');
            elseif ~isempty(vIdx)
                if ~app.IsCalibrated
                    error(['This file only contains sensor voltages. Load or enter a calibration on tab 1 first ' ...
                        'so they can be converted to concentration, or upload a file with concentration columns.']);
                end
                conc(:,1:numel(vIdx)) = voltsToConc(app,volt(:,1:numel(vIdx)));
                nT = numel(vIdx); used = strjoin(string(tbl.Properties.VariableNames([tIdx vIdx])),', ');
            else
                error('No concentration columns were found in the CSV.');
            end
            keep = isfinite(t);
            t = t(keep); conc = conc(keep,:); volt = volt(keep,:);
            if isempty(t) || all(isnan(conc),'all')
                error('The CSV has no usable numeric time and concentration values.');
            end
            [t,ord] = sort(t); conc = conc(ord,:); volt = volt(ord,:);
            nT = max(1,min(3,nT));
        end

        function CalTypeEqPushed(app,~)
            % Skip the calibration steps by typing the equation V = slope*ln(C) + intercept
            if app.Running
                uialert(app.UIFigure,'Stop the data collection before changing the calibration.','Experiment running'); return
            end
            if app.IsCalibrated
                eq0 = sprintf('V = %.4f*ln(C) + %.4f',app.CalSlope,app.CalIntercept);
                lo0 = min(app.CalConcs); hi0 = max(app.CalConcs);
            else
                pf = fitStandardCurve(app,app.PrevCalConcData,app.PrevCalVoltData);
                eq0 = sprintf('V = %.4f*ln(C) + %.4f',pf.Slope,pf.Intercept);
                lo0 = min(pf.Concs); hi0 = max(pf.Concs);
            end
            prompt = {['Equation: sensor voltage V (volts) as a function of saline concentration C (% w/v), ' ...
                'e.g.  V = 0.45*ln(C) + 2.30   (ln and log both mean the natural log)'], ...
                'Lowest concentration the equation is valid for (% w/v):', ...
                'Highest concentration the equation is valid for (% w/v):'};
            answer = {eq0,sprintf('%.5g',lo0),sprintf('%.5g',hi0)};
            while true
                answer = inputdlg(prompt,'Type in a calibration equation',[1 70;1 70;1 70],answer);
                if isempty(answer), return; end
                try
                    fit = fitFromTypedEquation(app,answer{1},str2double(answer{2}),str2double(answer{3}));
                    break
                catch ME
                    sel = uiconfirm(app.UIFigure,ME.message,'Invalid calibration equation', ...
                        'Options',{'Try again','Cancel'},'DefaultOption',1,'CancelOption',2,'Icon','warning');
                    if strcmp(sel,'Cancel'), return; end
                end
            end
            msg = sprintf(['Use this typed calibration?\n\nV = %.4f * ln(C) + %.4f\nC = exp((V - %.4f) / %.4f)\n' ...
                'Valid range: %.5g to %.5g %% w/v'],fit.Slope,fit.Intercept,fit.Intercept,fit.Slope,min(fit.Concs),max(fit.Concs));
            sel = uiconfirm(app.UIFigure,msg,'Typed calibration','Options',{'Use it','Cancel'},'DefaultOption',1,'CancelOption',2);
            if strcmp(sel,'Cancel'), return; end
            applyCalibrationFit(app,fit,'typed equation');
            app.MainTabs.SelectedTab = app.PKTab;
        end

        function fit = fitFromTypedEquation(~,txt,cmin,cmax)
            % Turn typed text such as  V = 0.45*ln(C) + 2.30  into slope/intercept of V = slope*ln(C) + intercept.
            s = strtrim(char(txt));
            if isempty(s), error('Type an equation first.'); end
            if contains(s,'=')
                parts = strsplit(s,'=');
                if numel(parts) ~= 2, error('Use a single equals sign, e.g.  V = 0.45*ln(C) + 2.30'); end
                if ~ismember(lower(strtrim(parts{1})),{'v','voltage','y'})
                    error('Put voltage on the left side, e.g.  V = 0.45*ln(C) + 2.30');
                end
                rhs = strtrim(parts{2});
            else
                rhs = s;
            end
            chk = regexprep(rhs,'(?<![A-Za-z_])(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?','0');
            if ~isempty(regexp(chk,'[^0-9A-Za-z_\s\.\+\-\*/\^\(\)]','once'))
                error('The equation contains unsupported characters. Use numbers, C, + - * / ^, parentheses and ln( ) or log( ).');
            end
            ids = lower(regexp(chk,'[A-Za-z_]\w*','match'));
            if ~all(ismember(ids,{'c','ln','log','log10','log2'}))
                error('Only the concentration C and the functions ln( ), log( ), log10( ), log2( ) can be used.');
            end
            expr = regexprep(lower(rhs),'(?<![a-z0-9_])ln\s*\(','log(');
            try
                f = str2func(['@(c) ' expr]);
                cs = [0.05 0.2 0.7 1.5];
                v1 = f(1); ve = f(exp(1));
                act = arrayfun(f,cs);
            catch
                error('The equation could not be read. Write it like  V = 0.45*ln(C) + 2.30  (use * for multiplication).');
            end
            slope = ve - v1; intercept = v1;
            pred = intercept + slope*log(cs);
            if ~isreal([slope intercept act]) || ~all(isfinite([slope intercept act])) || any(abs(act-pred) > 1e-6*max(1,abs(pred)))
                error('The equation must have the form  V = a*ln(C) + b  (a logarithmic standard curve).');
            end
            if slope <= 0
                error('Voltage should increase with concentration, so the ln(C) coefficient must be positive (you entered %.4g).',slope);
            end
            if ~(isfinite(cmin) && isfinite(cmax) && cmin > 0 && cmax > cmin)
                error('Enter a valid concentration range: lowest > 0 and highest > lowest (% w/v).');
            end
            cc = [cmin; cmax]; vv = slope*log(cc) + intercept;
            fit = struct('Slope',slope,'Intercept',intercept,'R2',NaN, ...
                'Concs',cc,'MeanV',vv,'RepConc',cc,'RepVolt',vv);
        end

        function UIFigureCloseRequest(app,~)
            delete(app);
        end
    end

    % ============================================================ AI REPORT TEXT
    methods (Static, Access = public)
        function rpt = makeAIReport(s)
            % Builds the plain-text/Markdown report that is pasted into an AI chat.
            s.N = min(s.N,size(s.C,2));
            names = {'central','peripheral 1','peripheral 2'};
            L = {};
            L{end+1} = '# Pharmacokinetic tank experiment - data for analysis';
            L{end+1} = sprintf('Generated: %s',char(datetime('now','Format','yyyy-MM-dd HH:mm')));
            L{end+1} = '';
            L{end+1} = '## System';
            L{end+1} = ['A physical compartment model made of tanks of water. A saline tracer is dosed into the ' ...
                'central tank (Tank 1) and an Arduino reads one voltage sensor per tank. Exchange between ' ...
                'neighbouring tanks is described by k12, k21, k23, k32; clearance from the central tank to an ' ...
                'excretion reservoir is k10.'];
            L{end+1} = sprintf('- Configuration: %d-compartment (%d tank(s) plus an excretion reservoir)',s.N,s.N);
            for k = 1:s.N
                L{end+1} = sprintf('- Tank %d = %s compartment',k,names{k});
            end
            if strcmp(s.DoseType,'Infusion')
                dose = sprintf('Infusion at %g mL/sec',s.DoseRate);
            else
                dose = sprintf('%s of %g mL',s.DoseType,s.DoseVol);
            end
            L{end+1} = ['- Dose: ' dose ' into Tank 1 (typed into the app as metadata; no pump is controlled)'];
            L{end+1} = sprintf('- Sampling interval: %g sec (%.3g Hz); planned run length: %g min',s.Rate,1/s.Rate,s.Duration);
            L{end+1} = '';
            L{end+1} = '## Sensor calibration';
            if s.IsCal
                L{end+1} = sprintf('- Standard curve: V = %.6f * ln(C) + %.6f  (C in %% w/v, V in volts)',s.Slope,s.Intercept);
                L{end+1} = sprintf('- Concentration is computed as C = exp((V - %.6f) / %.6f)',s.Intercept,s.Slope);
                if isnan(s.R2)
                    L{end+1} = '- The equation was typed in by the user (no R^2 available).';
                else
                    L{end+1} = sprintf('- R^2 of the fit: %.4f',s.R2);
                end
                if ~isempty(s.CalConcs)
                    L{end+1} = sprintf('- Calibrated range: %.5g to %.5g %% w/v',min(s.CalConcs),max(s.CalConcs));
                    L{end+1} = '- Standards (concentration in % w/v -> mean voltage in V):';
                    m = min(numel(s.CalConcs),numel(s.CalMeanV));
                    for i = 1:m
                        L{end+1} = sprintf('  - %.5g -> %.4f',s.CalConcs(i),s.CalMeanV(i));
                    end
                end
            else
                L{end+1} = '- Not calibrated: only the raw sensor voltage is meaningful.';
            end
            L{end+1} = '';
            L{end+1} = '## Measured data';
            n = numel(s.T);
            if n == 0
                L{end+1} = 'No experiment data has been collected yet.';
            else
                L{end+1} = sprintf('- %d samples spanning %.2f min',n,s.T(end)-s.T(1));
                for k = 1:s.N
                    x = s.Conc(:,k); v = s.C(:,k); ok = ~isnan(x);
                    ln = sprintf('- Tank %d: first V = %.4f, last V = %.4f',k,v(1),v(end));
                    if any(ok)
                        [mx,ix] = max(x);
                        ln = [ln sprintf('; peak %.5f %% w/v at %.2f min; last %.5f %% w/v', ...
                            mx,s.T(ix),x(find(ok,1,'last')))];
                    end
                    L{end+1} = ln;
                end
                idx = unique(round(linspace(1,n,min(n,s.MaxRows))));
                L{end+1} = '';
                L{end+1} = sprintf('Data table (%d of %d rows, evenly spaced):',numel(idx),n);
                L{end+1} = '```csv';
                hdr = 'Time_min';
                for k = 1:s.N, hdr = [hdr sprintf(',Tank%d_V,Tank%d_pctWV',k,k)]; end
                L{end+1} = hdr;
                for i = idx
                    row = sprintf('%.3f',s.T(i));
                    for k = 1:s.N, row = [row sprintf(',%.4f,%.5f',s.C(i,k),s.Conc(i,k))]; end
                    L{end+1} = row;
                end
                L{end+1} = '```';
            end
            L{end+1} = '';
            L{end+1} = '## Request';
            q = strtrim(char(s.Question));
            if isempty(q), q = 'Summarize these results and point out anything unusual.'; end
            L{end+1} = q;
            L{end+1} = 'Please state your assumptions, show the equations you use, and give units.';
            rpt = strjoin(L,newline);
        end
    end
    % ============================================================ LIFECYCLE
    methods (Access = public)
        function app = PKTankApp_final
            createComponents(app);
            registerApp(app,app.UIFigure);
            runStartupFcn(app,@startupFcn);
            if nargout == 0, clear app; end
        end

        function delete(app)
            try
                if ~isempty(app.Timer) && isvalid(app.Timer)
                    stop(app.Timer); delete(app.Timer);
                end
            catch
            end
            app.Arduino = [];
            if ~isempty(app.UIFigure) && isvalid(app.UIFigure)
                delete(app.UIFigure);
            end
        end
    end
end
