            void Log(string s)=>File.AppendAllText("trace.txt",s+"\n");
            Log($"Hosted Windows, {SystemParameters.PrimaryScreenWidth}x{SystemParameters.PrimaryScreenHeight}, dark={Dark}, HighContrast={SystemParameters.HighContrast}");
            // The two hosted processes share a user profile. Exercise the
            // persisted hidden state, then begin the next set with time shown.
            if(hideTime){Log("Restored hidden time on launch");ToggleTime();}
            int failures=0;
            void Check(bool value,string msg){if(!value){Log("FAIL "+msg);failures++;}}
            string Name(DependencyObject b)=>System.Windows.Automation.AutomationProperties.GetName(b);
            string ContentText(TextBlock t)=>new System.Windows.Documents.TextRange(t.ContentStart,t.ContentEnd).Text;
            IEnumerable<DependencyObject> All(DependencyObject obj){
                yield return obj;
                foreach(var child in LogicalTreeHelper.GetChildren(obj).OfType<DependencyObject>())
                    foreach(var v in All(child))yield return v;
            }
            Rect Box(FrameworkElement el,FrameworkElement? root=null)=>el.TransformToAncestor(root??shell).TransformBounds(new Rect(el.RenderSize));
            void Snap(string name,FrameworkElement? el=null){
                el??=shell;if(el is Panel p)p.Background=Paper;el.UpdateLayout();
                var bmp=new System.Windows.Media.Imaging.RenderTargetBitmap((int)el.ActualWidth,(int)el.ActualHeight,96,96,PixelFormats.Pbgra32);
                bmp.Render(el);var png=new System.Windows.Media.Imaging.PngBitmapEncoder();
                png.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(bmp));
                using var dest=File.Create(name+".png");png.Save(dest);
            }
            async Task Resize(int w,double scale=1,int height=700){
                shell.Width=w;shell.Height=height;
                fixtureScale=scale;ApplyAppearance();await Task.Delay(210);shell.UpdateLayout();
            }
            void Add(string title,string date){
                var parsed=ParseCapture(title,date);
                Accept(Call(new {op="save",task=parsed}));
            }
            Add("Review proposal at 11:30pm 45m",DayKey(DateTime.Today.AddDays(-1)));
            Add("Prepare an agenda for the design review 45m",Today);
            Add("Collect samples 15m","");
            Add("Confirm venue with the team","");
            Add("Book the train 15m",DayKey(DateTime.Today.AddDays(1)));
            var january=new DateTime(DateTime.Today.Year+1,1,9);
            Add("Call the team at 11:30pm 45m",DayKey(january));
            await Resize(750);
            var selectedNav=All(sidebar).OfType<Button>().Single(b=>Name(b).StartsWith("Open Today"));
            var hover=(Border)selectedNav.Template.FindName("Feedback",selectedNav);
            var focus=(Border)selectedNav.Template.FindName("Focus",selectedNav);
            void Hover(bool on)=>selectedNav.RaiseEvent(new MouseEventArgs(Mouse.PrimaryDevice,Environment.TickCount){RoutedEvent=on?Mouse.MouseEnterEvent:Mouse.MouseLeaveEvent});
            captureTitle.Focus();Hover(true);await Task.Delay(200);Snap("selected-hover");Log($"hover {hover.Opacity}, ring {focus.Opacity}");
            Check(hover.Opacity>.08&&focus.Opacity==0,"hover");
            Hover(false);selectedNav.Focus();await Task.Delay(190);Snap("selected-focus");Log($"focused {hover.Opacity}, ring {focus.Opacity}");
            Check(hover.Opacity<.01&&focus.Opacity>.7,"focus");
            Keyboard.ClearFocus();
            async Task Dest(string key){
                await Task.Delay(220);Snap(key);
                var h=placeholder!;var shortcut=All(capturePanel).OfType<TextBlock>().Single(b=>b.Text=="Ctrl+K");
                Log($"{key}: {h.Text} {Box(h)}, shortcut {shortcut.Visibility}, header {Box(header)}, viewport {Box(viewport)}");
                Check(h.IsVisible&&h.Text==Name(captureTitle)&&h.TextTrimming==TextTrimming.None&&(!shortcut.IsVisible||Box(h).Right+7<=Box(shortcut).Left),key+" destination");
                Check(!shortcut.IsVisible || h.ActualHeight<1.6*h.FontSize,key+" shortcut on wrapped hint");
                Check(All(header).OfType<Button>().Where(b=>b.IsVisible).All(b=>b.ActualWidth>=44&&b.ActualHeight>=44&&Box(b).Right<=shell.ActualWidth+1),key+" targets");
            }
            await Resize(564,2.25,644);await Dest("featured-225");
            Check(All(header).OfType<TextBlock>().Any(t=>t.Text.Contains("\u00a0")&&t.ActualHeight<1.6*t.FontSize),"short date");
            viewport.ScrollToEnd();await Task.Delay(180);Snap("featured-225-end");
            Navigate(Page.Inbox);await Dest("inbox-225");
            Navigate(Page.Upcoming);await Dest("upcoming-225");
            SelectDay(january);await Dest("selected-225");
            var selectedHeading=All(header).OfType<TextBlock>().Single(t=>Name(t)==january.ToLongDateString());
            Check(selectedHeading.Text.Contains("Jan\u00a09")&&selectedHeading.Text.Contains(january.Year.ToString())&&selectedHeading.ActualHeight<1.6*selectedHeading.FontSize,"January date");
            var overnight=All(rows).OfType<TextBlock>().Single(t=>ContentText(t).Contains("next\u00a0day"));
            Log($"January {selectedHeading.Text} {Box(selectedHeading)}, overnight {ContentText(overnight)} {Box(overnight)}");
            Check(ContentText(overnight).Contains("23:30\u2060–\u206000:15"),"January range");
            viewport.ScrollToEnd();await Task.Delay(200);Snap("selected-225-end");
            SelectDay(DateTime.Today.AddDays(1));await Dest("tomorrow-225");
            Navigate(Page.Today);await Resize(740);captureTitle.Text="Draft";captureTitle.Clear();await Dest("featured");
            Navigate(Page.Inbox);await Dest("inbox");
            Navigate(Page.Progress);await Task.Delay(250);Snap("progress");
            Navigate(Page.Today);
            _=Dispatcher.InvokeAsync(async ()=>{
                await Task.Delay(340);var win=OwnedWindows.OfType<Window>().Single(w=>w.IsVisible);
                Snap("suggestions",(FrameworkElement)win.Content);win.Close();
            });
            Suggestions();
            var item=state!["tasks"]!.AsArray().OfType<JsonNode>().Single(v=>v["title"]!.ToString().StartsWith("Review"));
            Accept(Call(new{op="start",target=item["id"],version=item["version"],minutes=60,today=Today}));
            await Task.Delay(230);
            Button RowPhase()=>All(rows).OfType<Planner.Components.TimerDisclosure>().Single();
            Button ScheduleAction()=>All(rows).OfType<Button>().Single(b=>Name(b).StartsWith("Move to today:"));
            void CheckRing(){
                var b=RowPhase();var ring=Box((Border)b.Template.FindName("Focus",b));
                var label=Box(All(b).OfType<TextBlock>().Single());
                var arrow=Box(All(b).OfType<System.Windows.Shapes.Path>().Single());
                Log($"{Name(b)} focus outline {ring}, text {label}, chevron {arrow}, schedule gap {Box(b).Left-Box(ScheduleAction()).Right}");
                Check(label.Left-ring.Left>=9&&ring.Right-arrow.Right>=5&&Box(b).Left-Box(ScheduleAction()).Right>=12,"phase inset");
            }
            var a=RowPhase();a.Focus();Snap("active-keyboard");
            CheckRing();
            Log(Name(a)+" player "+ContentText(clock));
            Check(Name(a).EndsWith("Starting focus")&&ContentText(clock).StartsWith("Focus in"),"preparation");
            var initial=Box(a);var agendaMove=Box(ScheduleAction());
            var intervalLength=(long)session!["end"]!-(long)session["start"]!;
            await Task.Delay(1050);
            Accept(Call(new{op="pause",target=session!["id"]}));await Task.Delay(290);
            var frozen=clockDigits.Text;
            Log($"Engine paused preparation: {Name(RowPhase())}, {ContentText(clock)}, UIA {Name(clock)}");
            Snap("engine-paused-preparation");
            Check(Preparing(session!)&&Name(clock).Contains("Paused before focus")&&Name(RowPhase()).Contains("Paused before focus")&&frozen.StartsWith("00:0"),"engine paused before focus");
            await Task.Delay(1100);Accept(Call(new{op="read"}));UpdateClock();
            Check(clockDigits.Text==frozen&&Box(RowPhase())==initial&&Box(ScheduleAction())==agendaMove,"frozen countdown and anchors");
            Accept(Call(new{op="resume",target=session!["id"]}));await Task.Delay(270);
            Check(Name(RowPhase()).EndsWith("Starting focus")&&Box(RowPhase())==initial&&Box(ScheduleAction())==agendaMove,"engine resume preparation");
            Log($"Resumed preparation: {Name(RowPhase())}, {ContentText(clock)}");
            Snap("engine-resumed-preparation");
            await Task.Delay(4300);Accept(Call(new{op="read"}));await Task.Delay(320);
            Log($"After countdown: {Name(RowPhase())}, {ContentText(clock)}, interval duration={(long)session!["end"]!-(long)session["start"]!}");
            Check(!Preparing(session!)&&Name(RowPhase()).EndsWith("Focusing")&&(long)session!["end"]!-(long)session["start"]! ==intervalLength,"full interval after native preparation");
            Snap("engine-after-preparation");
            // Exercise fixed, reproducible phase boundaries in real WPF using
            // copies of the native engine session. Never change the host clock.
            void PhaseFixture(int seconds=3600,bool paused=true,bool rest=false,bool count=false,bool prep=false,bool retained=false,bool notes=false,bool longNote=false){
                var next=state!.DeepClone();next["serial"]=(long)state["serial"]!+1;
                var s=next["session"]!;
                var now=DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()+(long)next["offset"]!;
                s["preparing"]=prep;s["resting"]=rest;s["pause"]=paused?now:null;
                s["start"]=prep?now+(paused?3000:5000):now-(count?seconds*1000L:rest||seconds==86400?0:1200000L);
                s["end"]=(prep?(long)s["start"]!:now)+seconds*1000L;s["countUp"]=count;
                s["remainingFocus"]=rest&&!retained?15:0;s["keepOpen"]=true;
                var task=next["tasks"]!.AsArray().OfType<JsonNode>().Single(t=>t["id"]!.ToString()==s["task"]!.ToString());
                task["resumeNote"]=notes?"Check the final cost estimates before sharing the proposal.":"";
                if(longNote)task["resumeNote"]=task["resumeNote"]!.ToString()+" Include a summary of the costs, project milestones and key dates for the design and engineering teams. Check the signed copy is attached.";
                task["subtasks"]=notes?JsonNode.Parse("""[{"title":"Review the budget with the team","done":false}]"""):new JsonArray();
                Accept(next);UpdateClock();
            }
            PhaseFixture(paused:false,rest:true,prep:true);await Task.Delay(280);Snap("starting-break");
            CheckRing();
            Check(Name(RowPhase()).EndsWith("Starting break")&&ContentText(clock).StartsWith("Break in")&&Box(RowPhase())==initial&&Box(ScheduleAction())==agendaMove,"break prep");
            Log(Name(RowPhase())+" player "+ContentText(clock));
            PhaseFixture();await Task.Delay(310);
            var sizes=new Dictionary<int,double>();
            foreach(var w in new[]{699,700,735,740,746,747,900}){
                await Resize(w);Snap($"overnight-{w}");
                var meta=All(taskButtons[0]).OfType<TextBlock>().Single(t=>ContentText(t).Contains("Yesterday"));
                var move=ScheduleAction();var txt=ContentText(meta);
                sizes[w]=Box(taskButtons[0]).Height;
                Log($"width {w} overnight {txt} {Box(meta)} move {Box(move)} phase {Box(RowPhase())} edit height {sizes[w]}");
                Check(txt.Contains("next\u00a0day")&&meta.ActualHeight<=19&&Box(RowPhase()).Left-Box(move).Right>=11.9,"overnight "+w);
            }
            Check(sizes[746]==sizes[747],"747 reflow");
            var captionThreshold=0;
            for(int w=780;w<=830;w++){
                shell.Width=w;shell.UpdateLayout();
                var meta=All(taskButtons[0]).OfType<TextBlock>().Single(t=>ContentText(t).Contains("Yesterday"));
                Check(meta.ActualHeight<=19,"caption reflow "+w);
                if(ScheduleAction().ActualWidth>50&&captionThreshold==0){
                    captionThreshold=w;Log($"caption first visible {w} text {Box(meta)} schedule {Box(ScheduleAction())}");Snap("schedule-threshold");
                }
            }
            Check(captionThreshold>780,"caption measurement");
            async Task Clocks(string key){
                await Task.Delay(290);
                foreach(int w in new[]{610,746,747}){
                    await Resize(w);var visible=ContentText(clock);
                    var sample=new TextBlock{FontFamily=clock.FontFamily,FontSize=clock.FontSize};
                    System.Windows.Documents.Typography.SetNumeralAlignment(sample,FontNumeralAlignment.Tabular);
                    foreach(var run in clock.Inlines.OfType<System.Windows.Documents.Run>())sample.Inlines.Add(new System.Windows.Documents.Run(run.Text){FontSize=run.FontSize});
                    sample.Measure(new Size(double.PositiveInfinity,double.PositiveInfinity));
                    var primary=All(timerRow).OfType<Button>().First(b=>Name(b) is "Pause" or "Resume");
                    Snap($"{key}-{viewport.ActualWidth}");
                    Log($"{key}: {visible} needs {sample.DesiredSize.Width} available {clock.ActualWidth}, {Name(primary)} {Box(primary)}, width {viewport.ActualWidth}");
                    Check(sample.DesiredSize.Width+1<=Box(primary).Left-Box(clock).Left-(w==747?9:7)&&primary.ActualHeight>=44&&clockDigits.Text.Length>0,"clock "+key+" "+w);
                    Check(clock.FontSize==(w==747?21:18),"clock mode "+key+" "+w);
                    if(key=="hour")Check(clockDigits.Text=="1:00:00"&&Name(primary)=="Resume","hour resume "+w);
                }
            }
            await Clocks("hour");PhaseFixture(86400);await Clocks("maximum");
            PhaseFixture(300,rest:true);await Clocks("paused-break");
            PhaseFixture(86400,paused:false,count:true);await Clocks("count-up");
            PhaseFixture(86400,count:true);await Clocks("count-up-paused");
            async Task PreparationChecks(int client,double scale){
                await Resize(client,scale);
                Button Transport()=>All(timerRow).OfType<Button>().Single(b=>Name(b) is "Pause" or "Resume");
                Rect? action=null,disclosure=null,scheduleBounds=null;
                foreach(bool rest in new[]{false,true}){
                    var phaseName=rest?"break":"focus";
                    var expected="Paused before "+phaseName;
                    foreach(bool hidden in new[]{false,true}){
                        if(hideTime!=hidden)ToggleTime();
                        PhaseFixture(rest?300:1500,paused:false,rest:rest,prep:true);await Task.Delay(280);
                        action??=Box(Transport());disclosure??=Box(RowPhase());scheduleBounds??=Box(ScheduleAction());
                        Check(Box(Transport())==action.Value&&Name(Transport())=="Pause","running preparation anchor");
                        PhaseFixture(rest?300:1500,rest:rest,prep:true);await Task.Delay(300);
                        var key=$"before-{phaseName}-{client}"+(hidden?"-hidden":"");
                        var primary=Transport();var label=ContentText(clock);
                        var sample=new TextBlock{FontFamily=clock.FontFamily,FontSize=clock.FontSize};
                        System.Windows.Documents.Typography.SetNumeralAlignment(sample,FontNumeralAlignment.Tabular);
                        foreach(var run in clock.Inlines.OfType<System.Windows.Documents.Run>())sample.Inlines.Add(new System.Windows.Documents.Run(run.Text){FontSize=run.FontSize});
                        sample.Measure(new Size(double.PositiveInfinity,double.PositiveInfinity));
                        Log($"{key} '{label}' UIA '{Name(clock)}' {Name(RowPhase())}, clock {Box(clock)} needs {sample.DesiredSize.Width}, {Name(primary)} {Box(primary)}, schedule {Box(ScheduleAction())}");
                        Snap(key);
                        if(!hidden){
                            var digitsBounds=clockDigits.ContentEnd.GetCharacterRect(System.Windows.Documents.LogicalDirection.Backward);
                            Log($"{key} last digit right {digitsBounds.Right}/{clock.ActualWidth}");
                            Check(digitsBounds.Right<=clock.ActualWidth+1,key+" last digit inside content");
                        }
                        Check(Name(clock).StartsWith(expected)&&Name(RowPhase()).EndsWith(expected)&&
                            clockDigits.Text==(hidden?"":"00:03")&&(hidden?Name(clock)==expected:Name(clock).Contains("3 seconds remaining")),key+" spoken status");
                        Check((hidden?miniProgress==null:Math.Abs(miniProgress!.ScaleX-.4)<.001)&&Name(primary)=="Resume"&&
                            (Box(primary).TopLeft-action.Value.TopLeft).Length<=1&&Box(RowPhase())==disclosure.Value&&Box(ScheduleAction())==scheduleBounds.Value,key+" stable paused preparation");
                        Check(sample.DesiredSize.Width<=clock.ActualWidth+1&&Box(RowPhase()).Left-Box(ScheduleAction()).Right>=12,key+" no clipping");
                        PhaseFixture(rest?300:1500,rest:rest);await Task.Delay(280);
                        if(client==564||client==747)Snap(key+"-interval");
                        Check(Phase(session!)==(rest?"Break paused":"Paused")&&Name(clock).StartsWith(Phase(session!))&&
                            (Box(Transport()).TopLeft-action.Value.TopLeft).Length<=1&&Box(RowPhase())==disclosure.Value,key+" distinct active pause");
                    }
                }
                if(hideTime)ToggleTime();
            }
            await PreparationChecks(610,1);await PreparationChecks(700,1);await PreparationChecks(746,1);await PreparationChecks(747,1);
            await PreparationChecks(564,2.25);
            async Task TabChecks(int width,double scale){
                Navigate(Page.Today);await Resize(width,scale);
                captureTitle.Text="Keep this draft";
                Rect? first=null;var id=session!["id"]!.ToString();
                foreach(bool paused in new[]{false,true}){
                    PhaseFixture(1500,paused:paused);await Task.Delay(340);
                    var deadline=(long)session!["end"]!;
                    var startTime=Remaining(session);var oldDigits=clockDigits.Text;
                    foreach(var target in new[]{Page.Today,Page.Inbox,Page.Upcoming,Page.Progress,Page.Today}){
                        Navigate(target);await Task.Delay(260);UpdateClock();shell.UpdateLayout();
                        var main=All(timerRow).OfType<Button>().Single(b=>Name(b)==(paused?"Resume":"Pause"));
                        var rect=Box(main);first??=rect;
                        Log($"{width} {scale}x {target} {Name(main)} {rect}, {clockDigits.Text}");
                        Check(page==target&&main.IsVisible&&main.ActualHeight>=44&&rect.Bottom<=shell.ActualHeight&&
                            (rect.TopLeft-first.Value.TopLeft).Length<=1&&(rect.BottomRight-first.Value.BottomRight).Length<=1,
                            $"stationary player {width} {target} {paused}");
                        Check(session!["id"]!.ToString()==id&&(long)session["end"]! ==deadline,"deadline across tabs");
                        if(target==Page.Today)Check(captureTitle.Text=="Keep this draft"&&All(rows).OfType<Planner.Components.TimerDisclosure>().Count()==1,"active once and draft restored");
                        if(width==724||width==1100)Snap($"tabs-{width}-{target}-{Name(main)}");
                    }
                    Check(paused?Remaining(session!)==startTime&&clockDigits.Text==oldDigits:Remaining(session!)<startTime-1000&&clockDigits.Text!=oldDigits,"active clock across tabs "+width);
                }
                captureTitle.Clear();
            }
            void Advance(object? source,EventArgs args)=>UpdateClock();
            tick.Tick+=Advance;
            void Replay(JsonNode sample){
                var next=sample.DeepClone();next["serial"]=(long)state!["serial"]!+1;
                Accept(next);UpdateClock();
            }
            var completePlan=state!.DeepClone();
            var only=completePlan.DeepClone();
            var oneList=only["tasks"]!.AsArray();
            foreach(var t in oneList.ToArray())if(t!["id"]!.ToString()!=item["id"]!.ToString())oneList.Remove(t);
            Replay(only);
            await TabChecks(724,1);await TabChecks(747,1);await TabChecks(1100,2.25);
            Activate();await Resize(724,1,604);
            PhaseFixture(1297,paused:false);await Task.Delay(330);
            Rect PauseRect()=>Box(All(timerRow).OfType<Button>().Single(b=>Name(b)=="Pause"));
            var alonePause=PauseRect();
            var singlePlan=state!.DeepClone();var withSecond=singlePlan.DeepClone();
            withSecond["tasks"]!.AsArray().Add(completePlan["tasks"]!.AsArray().First(t=>t!["day"]!.ToString()==Today)!.DeepClone());
            Replay(withSecond);await Task.Delay(300);Snap("active-second");
            Check(PauseRect()==alonePause&&taskButtons.Count==2,"second task stability");
            Replay(singlePlan);await Task.Delay(300);Snap("active-only");
            Check(PauseRect()==alonePause&&taskButtons.Count==1,"single task stability");
            foreach(var sourceName in new[]{"Collect samples","Book the train"}){
                var sample=completePlan.DeepClone();
                var current=sample["tasks"]!.AsArray().First(t=>t!["title"]!.ToString().StartsWith(sourceName))!;
                var originalDay=current["day"]!.ToString();
                sample["session"]=singlePlan["session"]!.DeepClone();
                sample["session"]!["task"]=current["id"]!.ToString();sample["session"]!["title"]=current["title"]!.ToString();
                Navigate(originalDay==""?Page.Inbox:Page.Upcoming);Replay(sample);await Task.Delay(290);
                Navigate(Page.Today);await Task.Delay(280);
                taskButtons[0].Focus();await SendKeys("{DOWN}");Check(taskButtons[1].IsKeyboardFocused,"next task "+sourceName);
                await SendKeys("{UP}");Check(taskButtons[0].IsKeyboardFocused,"return to active "+sourceName);
                Snap(originalDay==""?"active-inbox":"active-future");
                Log($"Active from '{originalDay}': {Name(RowPhase())}, first {Name(taskButtons[0])}, Pause {PauseRect()}");
                Check(Name(RowPhase()).Contains(sourceName)&&All(taskButtons[0]).OfType<TextBlock>().Any(t=>t.Text.StartsWith(sourceName))&&
                    PauseRect()==alonePause&&SessionTask(session!)!["day"]!.ToString()==originalDay,"source "+sourceName);
            }
            Replay(completePlan);await Task.Delay(280);
            foreach(var width in new[]{700,900,1100}){
                await Resize(width,2.25,820);updateSidebar!(1672);shell.UpdateLayout();
                var nav=All(sidebar).OfType<Button>().ToList();
                var inbox=nav.Single(b=>Name(b).StartsWith("Open Inbox"));inbox.Focus();await Task.Delay(150);
                var number=All(inbox).OfType<TextBlock>().Single(t=>t.Text=="999+");
                var icon=All(inbox).OfType<System.Windows.Shapes.Path>().Single();
                Check(nav.Count==6&&Name(inbox).Contains("1672 open")&&inbox.ToolTip.ToString()!.Contains("1672")&&
                    number.IsVisible&&number.ActualHeight<number.FontSize*1.6&&Box(number).Left>=Box(icon).Right+2,"Inbox "+width);
                Log($"{width} {Name(inbox)}, displayed {number.Text} {Box(number)}, icon {Box(icon)}");
                foreach(var button in nav){
                    var label=All(button).OfType<TextBlock>().Single(t=>t.Text!=""&&t!=number);
                    Log($"{label.Text} {Box(label)} {label.FontSize:F1} target {Box(button)}");
                    Check(label.IsVisible&&label.ActualHeight<label.FontSize*1.6&&Box(button).Contains(Box(label))&&button.ActualHeight>=44&&Box(button).Bottom<=shell.ActualHeight,"label "+label.Text+" "+width);
                }
                Snap($"sidebar-{width}-225");
            }
            Keyboard.ClearFocus();
            await Resize(724,1,604);PhaseFixture(1297,paused:false);
            captureTitle.Text="Keep this draft";await Task.Delay(380);
            void FocusFrame(string key,Button b,FrameworkElement root){
                root.UpdateLayout();
                var ring=(Border)b.Template.FindName("Focus",b);
                var layer=System.Windows.Documents.AdornerLayer.GetAdornerLayer(b);
                var adorners=layer?.GetAdorners(b)?.Length??0;
                Log($"{key}: {Name(b)} focused={b.IsKeyboardFocused}, target={Box(b,root)}, ring={Box(ring,root)} thickness={ring.BorderThickness.Left} opacity={ring.Opacity} radius={ring.CornerRadius.TopLeft}, adorners={adorners}, FocusVisualStyle null={b.FocusVisualStyle==null}");
                if(ring.Opacity>0&&ring.BorderBrush is SolidColorBrush ink){
                    var bg=(root==shell?phaseField:Paper).Color;
                    var alpha=ring.Opacity*ink.Opacity*ink.Color.A/255;
                    double Channel(double value){value/=255;return value<=.04045?value/12.92:Math.Pow((value+.055)/1.055,2.4);}
                    double Luma(double r,double g,double blue)=>.2126*Channel(r)+.7152*Channel(g)+.0722*Channel(blue)+.05;
                    double Composite(byte front,byte back)=>front*alpha+back*(1-alpha);
                    var light=Luma(Composite(ink.Color.R,bg.R),Composite(ink.Color.G,bg.G),Composite(ink.Color.B,bg.B));
                    var canvas=Luma(bg.R,bg.G,bg.B);
                    double ratio=Math.Max(light,canvas)/Math.Min(light,canvas);
                    Log($"{key} ring contrast {ratio:F2}:1 {ink.Color} alpha {alpha} over {bg}");
                    Check(ratio>=3,key+" ring contrast");
                }
                Check(b.IsKeyboardFocused&&b.ActualWidth>=44&&b.ActualHeight>=44&&
                    ring.Opacity>=.79&&ring.CornerRadius.TopLeft>0&&adorners==0&&b.FocusVisualStyle==null,key+" single visible focus");
                Snap(key,root);
                var origin=root.PointToScreen(new Point());
                if(origin.X<0||origin.Y<0||origin.X+root.ActualWidth>SystemParameters.PrimaryScreenWidth||origin.Y+root.ActualHeight>SystemParameters.PrimaryScreenHeight)return;
                using var pixels=new System.Drawing.Bitmap((int)root.ActualWidth,(int)root.ActualHeight);
                using var g=System.Drawing.Graphics.FromImage(pixels);
                g.CopyFromScreen((int)origin.X,(int)origin.Y,0,0,pixels.Size);
                pixels.Save(key+"-desktop.png",System.Drawing.Imaging.ImageFormat.Png);
            }
            async Task SendKeys(string keys,int wait=240){
                // Send real down/up events to the hosted desktop. SendWait
                // pumps a nested Windows Forms loop that consumes WPF traversal.
                var shifted=keys.StartsWith("+");
                if(shifted){NativeKey(16,0,0,UIntPtr.Zero);await Task.Delay(30);}
                foreach(var k in keys.TrimStart('+').Split(new[]{'{','}'},StringSplitOptions.RemoveEmptyEntries)){
                    byte code=k switch{"TAB"=>9,"ENTER"=>13,"ESC"=>27,"PGUP"=>33,"PGDN"=>34,"HOME"=>36,"UP"=>38,"DOWN"=>40,"F10"=>121,_=>throw new Exception(k)};
                    uint flags=code>=33&&code<=40?1u:0u;
                    NativeKey(code,0,flags,UIntPtr.Zero);await Task.Delay(30);NativeKey(code,0,flags|2,UIntPtr.Zero);await Task.Delay(35);
                }
                if(shifted)NativeKey(16,0,2,UIntPtr.Zero);
                await Task.Delay(wait);
                Log($"Keys {keys}: {FocusLocation()}");
            }
            var finishButton=All(timerRow).OfType<Button>().Single(b=>Name(b)=="Finish task");
            var moreButton=All(timerRow).OfType<Button>().Single(b=>Name(b)=="Timer options");
            finishButton.Focus();await SendKeys("{TAB}");
            FocusFrame("keyboard-tab",moreButton,shell);
            await SendKeys("+{TAB}");
            Check(finishButton.IsKeyboardFocused&&((Border)moreButton.Template.FindName("Focus",moreButton)).Opacity==0,"focus clears when leaving Timer options");
            await SendKeys("{TAB}");
            moreButton.Focus();await SendKeys("+{F10}");Check(moreButton.ContextMenu!.IsOpen,"Shift F10");
            await SendKeys("{ESC}");FocusFrame("keyboard-escape",moreButton,shell);
            moreButton.Focus();await SendKeys("+{F10}");
            var activeMenu=moreButton.ContextMenu!.Items.OfType<MenuItem>().ToList();
            var menuIndex=activeMenu.FindIndex(it=>it.Header.ToString()==Design.ImmersiveMode);
            Check(menuIndex>=0,"active immersive choice");
            await SendKeys("{HOME}"+string.Concat(Enumerable.Repeat("{DOWN}",Math.Max(0,menuIndex))));
            Check(activeMenu[menuIndex].IsKeyboardFocused,"keyboard to immersive mode");
            if(activeMenu[menuIndex].IsKeyboardFocused)await SendKeys("{ENTER}",410);
            Check(immersive!=null,"active immersive via keys");
            if(immersive!=null)Snap("keyboard-immersive",immersive);
            await SendKeys("{ESC}",430);
            FocusFrame("keyboard-restored",moreButton,shell);
            Check(immersive==null&&captureTitle.Text=="Keep this draft"&&session!["pause"]==null,"draft and running on exit");
            tick.Tick-=Advance;
            captureTitle.Clear();Keyboard.ClearFocus();
            await Resize(747);
            PhaseFixture(3600,paused:false);await Task.Delay(320);
            Log($"progress before reversal {miniProgress?.ScaleX}");
            Check(miniProgress?.ScaleX is >.2 and <.4,"partial progress");
            PhaseFixture();await Task.Delay(90);var color=phaseInk.Color;Snap("phase-mid");
            PhaseFixture(paused:false);Log($"phase interruption {color} -> {phaseInk.Color}");
            Check(color==phaseInk.Color&&color!=Accent.Color&&color!=Paused.Color,"intermediate phase");
            await Task.Delay(300);
            Expand();var sheet=overlay!;var slide=(TranslateTransform)((UIElement)sheet.Content).RenderTransform;
            await Task.Delay(85);double y=slide.Y,opacity=sheet.Opacity;var partial=focusProgress!.ScaleX;
            Snap("reversal-before",sheet);sheet.Close();Snap("reversal-after",sheet);
            Log($"reverse Y {y}->{slide.Y}, opacity {opacity}->{sheet.Opacity}, progress {partial}->{focusProgress?.ScaleX}");
            Check(y>0&&y<sheet.ActualHeight&&Math.Abs(y-slide.Y)<.001&&opacity==sheet.Opacity&&partial>.2&&partial<.4,"reversal");
            await Task.Delay(330);
            fixtureMotion=false;PhaseFixture();await Task.Delay(140);Expand();overlay!.UpdateLayout();Snap("reduced",overlay);
            Check(phaseInk.Color==Paused.Color&&overlay.Opacity==1&&((TranslateTransform)((UIElement)overlay.Content).RenderTransform).Y==0,"reduced");
            ToggleTime();overlay.UpdateLayout();Snap("hidden-immediate",overlay);
            Check(largeClock!.Text==""&&focusProgress==null,"expanded privacy");
            overlay.Close();shell.UpdateLayout();Snap("hidden-plan");
            Check(clockDigits.Text==""&&miniProgress==null,"compact privacy");
            Log($"reduced: immediate open, hidden clock '{clockDigits.Text}', no progress {miniProgress==null}");
            ToggleTime();fixtureMotion=true;
            await Resize(564,2.25,644);
            Keyboard.ClearFocus();viewport.ScrollToTop();await Task.Delay(180);Snap("narrow-focus");
            Log($"narrow viewport {Box(viewport)}, schedule {Box(ScheduleAction())}, phase {Box(RowPhase())}");
            Check(Box(RowPhase()).Left-Box(ScheduleAction()).Right>=12&&Box(RowPhase()).Bottom<=Box(viewport).Bottom,"225% disclosure");
            var resume=All(timerRow).OfType<Button>().Single(b=>Name(b)=="Resume");
            var pill=Box((Border)resume.Template.FindName("Face",resume));var verb=Box(All(resume).OfType<TextBlock>().Single());
            var opt=All(timerRow).OfType<Button>().Single(b=>Name(b)=="Timer options");
            Log($"225% Resume {pill}, label {verb}, right padding {pill.Right-verb.Right}, options {Box(opt)}");
            Check(pill.Right-verb.Right>=11&&Box(opt).Bottom<=pill.Top&&Box(opt).Width>=44,"narrow padding");
            viewport.ScrollToVerticalOffset(Box(RowPhase()).Bottom-Box(viewport).Bottom+8);
            await Task.Delay(180);Snap("narrow-focus-end");
            PhaseFixture(86400,paused:false,count:true);await Task.Delay(320);Snap("narrow-count-up");
            Log($"225% starting at 24h count-up {Box(clock)}, {ContentText(clock)}");
            Check(Box(clock).Right<Box(timerRow).Right&&clock.ActualWidth>=366,"narrow count-up");
            await Resize(730,2.25);
            PhaseFixture(paused:false,notes:true);await Task.Delay(300);Expand();await Task.Delay(400);
            var points=new Dictionary<string,Rect>();var ends=new Dictionary<string,Rect>();
            async Task Expanded(string id){
                await Task.Delay(340);var win=overlay!;
                var primary=All(win).OfType<Button>().Single(b=>Name(b) is "Pause" or "Resume");
                var secondary=All(win).OfType<Button>().Single(b=>Name(b) is "Finish task" or "Skip break");
                var view=All(win).OfType<ScrollViewer>().First();
                var p=points[id]=Box(primary,win);var q=ends[id]=Box(secondary,win);
                Log($"{id} {Name(primary)} {p} {Name(secondary)} {q} scroll {view.ScrollableHeight}");
                Snap("expanded-"+id,win);
                Check(q.Right<=win.ActualWidth&&p.Left>=0&&p.Bottom<=win.ActualHeight&&Box(largeClock!,win).Bottom<p.Top,"expanded bounds "+id);
                if(id=="scroll"){
                    var note=All(view).OfType<TextBlock>().Single(b=>b.Text.StartsWith("Resume:"));
                    var inset=Box(view,win).Right-Box(note,win).Right;
                    Log($"225% scroll {Box(view,win)} note {Box(note,win)} right inset {inset}");
                    Check(view.ScrollableHeight>0&&inset>=16,"scrollbar inset");
                }else Check(view.ScrollableHeight==0,"expanded sample visible "+id);
                Check(All(win).OfType<Button>().Where(b=>b.IsVisible).All(b=>Box(b,win).Bottom<=win.ActualHeight+1&&Box(b,win).Right<=win.ActualWidth+1&&b.ActualHeight>=44),"expanded actions "+id);
                if(view.ScrollableHeight>0){
                    var initialDigits=Box(largeClock!,win);
                    var step=All(view).OfType<CheckBox>().Single(b=>Name(b).StartsWith("Next step"));
                    var note=All(view).OfType<TextBlock>().Single(b=>b.Text.StartsWith("Resume:"));
                    var fade=((Grid)view.Parent).Children.OfType<Border>().Single(b=>b.OpacityMask is LinearGradientBrush);
                    Log($"fade {Box(fade,win)} visible {fade.IsVisible} scroll {view.VerticalOffset} content viewport width {view.ViewportWidth}");
                    Check(fade.IsVisible&&!fade.IsHitTestVisible&&fade.ActualWidth<=view.ViewportWidth+1&&Math.Abs(Box(fade,win).Bottom-Box(view,win).Bottom)<=1.1,"fade within text area");
                    using(var picture=File.OpenRead("expanded-scroll.png")){
                        var source=System.Windows.Media.Imaging.BitmapFrame.Create(picture);
                        var image=new System.Windows.Media.Imaging.FormatConvertedBitmap(source,PixelFormats.Bgra32,null,0);
                        var area=new Int32Rect((int)Box(note,win).Left,(int)Math.Ceiling(Box(view,win).Bottom)-6,(int)note.ActualWidth,6);
                        var data=new byte[area.Width*area.Height*4];image.CopyPixels(area,data,area.Width*4,0);
                        int fragments=0;
                        for(int i=0;i<data.Length;i+=4)if(Math.Abs(data[i+2]-Paper.Color.R)>2||Math.Abs(data[i+1]-Paper.Color.G)>2||Math.Abs(data[i]-Paper.Color.B)>2)fragments++;
                        Log($"Initial six-pixel edge {area}: {fragments} non-canvas pixels");
                        Check(fragments==0,"partial next line");
                    }
                    Check(view.VerticalOffset==0&&note.Text.EndsWith("is attached."),"entire note at top");
                    void Wheel(int delta)=>view.RaiseEvent(new MouseWheelEventArgs(Mouse.PrimaryDevice,Environment.TickCount,delta){RoutedEvent=UIElement.MouseWheelEvent});
                    Wheel(-120);await Task.Delay(190);Log("wheel down "+view.VerticalOffset);
                    Check(view.VerticalOffset>0,"wheel down");
                    view.ScrollToVerticalOffset(view.ScrollableHeight/2);await Task.Delay(140);Snap("expanded-"+id+"-mid",win);
                    Check(Box(primary,win)==p&&Box(secondary,win)==q&&Box(largeClock!,win)==initialDigits,"mid scroll anchors");
                    view.Focus();await SendKeys("{PGDN}");Log($"PageDown {view.VerticalOffset}/{view.ScrollableHeight} focus={view.IsKeyboardFocused}");
                    Check(Math.Abs(view.VerticalOffset-view.ScrollableHeight)<1,"PageDown reaches end");
                    view.ScrollToEnd();await Task.Delay(140);Snap("expanded-"+id+"-end",win);
                    Log($"End of note {Box(note,win).Bottom}, step {Box(step,win)}, viewport {Box(view,win)}");
                    Check(!fade.IsVisible&&Box(step,win).Bottom<=Box(view,win).Bottom+1&&Box(note,win).Bottom<=Box(view,win).Bottom&&Box(note,win).Bottom>Box(view,win).Top,"end and Next step visible");
                    Check(Box(primary,win)==p&&Box(secondary,win)==q&&Box(largeClock!,win)==initialDigits,"end anchors");
                    Wheel(120);await Task.Delay(180);Check(view.VerticalOffset<view.ScrollableHeight,"wheel up");
                    view.Focus();await SendKeys("{PGUP}");Check(view.VerticalOffset==0,"PageUp returns to top");
                    view.ScrollToTop();await Task.Delay(140);Snap("expanded-"+id+"-return",win);
                    Check(fade.IsVisible&&view.VerticalOffset==0&&Box(primary,win)==p&&Box(secondary,win)==q&&Box(largeClock!,win)==initialDigits,"top anchors");
                    await SendKeys("{TAB}",420);Snap("expanded-scroll-keyboard",win);
                    Log($"Keyboard step bottom inset {Box(view,win).Bottom-Box(step,win).Bottom}, offset {view.VerticalOffset}/{view.ScrollableHeight}");
                    Check(step.IsKeyboardFocused&&!fade.IsVisible&&Box(step,win).Bottom<=Box(view,win).Bottom-3.5&&Box(primary,win)==p&&Box(largeClock!,win)==initialDigits,"Next step focus");
                }
            }
            await Expanded("focus");PhaseFixture(notes:true);await Expanded("paused");
            var enlargedCapture=All(overlay!).OfType<Button>().Single(b=>Name(b)=="Capture a distraction");
            var enlargedEye=All(overlay!).OfType<Button>().Single(b=>Name(b)==Design.ImmersiveMode);
            var enlargedOptions=All(overlay!).OfType<Button>().Single(b=>Name(b)=="Timer options");
            enlargedCapture.Focus();await SendKeys("{TAB}");
            FocusFrame("expanded-tab",enlargedEye,overlay!);
            await SendKeys("{TAB}");FocusFrame("expanded-options-tab",enlargedOptions,overlay!);
            await SendKeys("+{TAB}");FocusFrame("expanded-backtab",enlargedEye,overlay!);
            if(enlargedEye.IsKeyboardFocused){
                await SendKeys("{ENTER}",350);Check(immersive!=null,"native eye activation");
                if(immersive!=null){
                    Snap("expanded-key-immersive",immersive);
                    await SendKeys("{ESC}",420);
                    FocusFrame("expanded-restored",enlargedEye,overlay!);
                    Check(immersive==null&&largeClock!.Text=="1:00:00","native eye return");
                }
            }
            PhaseFixture(notes:true,longNote:true);await Expanded("scroll");
            PhaseFixture(300,paused:false,rest:true,retained:true);await Expanded("break");
            Check(All(overlay!).OfType<Button>().Any(b=>Name(b)==FocusPlan.ContinueTask),"continue");
            PhaseFixture(300,rest:true,retained:true);await Expanded("break-paused");
            foreach(var set in new[]{points,ends})foreach(var r in set.Values)
                Check((r.TopLeft-set["focus"].TopLeft).Length<=1&&(r.BottomRight-set["focus"].BottomRight).Length<=1,"expanded anchor "+r);
            // The new eye is an independent native button. Exercise the
            // production routed key handlers and UI Automation invoke peers.
            Button Toolbar(string title)=>All(overlay!).OfType<Button>().Single(b=>Name(b)==title);
            Button Eye()=>Toolbar(Design.ImmersiveMode);
            Button Options()=>Toolbar("Timer options");
            string Status(DependencyObject item)=>System.Windows.Automation.AutomationProperties.GetItemStatus(item);
            bool KeyEvent(UIElement el,Key key,RoutedEvent route){
                var args=new KeyEventArgs(Keyboard.PrimaryDevice,PresentationSource.FromVisual(el)!,Environment.TickCount,key){RoutedEvent=route};
                el.RaiseEvent(args);return args.Handled;
            }
            void InvokeButton(Button b){
                var peer=new System.Windows.Automation.Peers.ButtonAutomationPeer(b);
                Check(peer.GetName()==Name(b)&&b.IsEnabled&&b.IsVisible,"button peer "+Name(b));
                ((System.Windows.Automation.Provider.IInvokeProvider)peer.GetPattern(System.Windows.Automation.Peers.PatternInterface.Invoke)!).Invoke();
            }
            async Task OpenEye(string key,bool keyboard){
                var eye=Eye();var options=Options();var win=overlay!;
                var capture=Toolbar("Capture a distraction");
                var before=session!.ToJsonString();
                capture.Focus();capture.MoveFocus(new TraversalRequest(FocusNavigationDirection.Next));
                Check(eye.IsKeyboardFocused,"capture to eye via Tab order "+key);
                eye.Focus();await Task.Delay(60);Snap(key+"-button",win);
                FocusFrame(key+"-focused",eye,win);
                var e=Box(eye,win);var m=Box(options,win);
                Log($"{key} capture {Box(capture,win)}, eye {e}, options {m}, focus {eye.IsKeyboardFocused}, hidden {hideTime}");
                Check(e.Width>=44&&e.Height>=44&&m.Width>=44&&m.Height>=44&&e.Left>=Box(capture,win).Right&&m.Left>=e.Right&&m.Right<=win.ActualWidth,"toolbar targets");
                if(key=="eye-paused"){
                    eye.MoveFocus(new TraversalRequest(FocusNavigationDirection.Next));
                    Check(options.IsKeyboardFocused,"eye to options via Tab order");
                    options.MoveFocus(new TraversalRequest(FocusNavigationDirection.Previous));
                    Check(eye.IsKeyboardFocused,"reverse Tab to eye");eye.Focus();
                }
                if(keyboard){
                    bool handled=KeyEvent(eye,Key.Enter,Keyboard.KeyDownEvent);
                    Log("eye Enter handled="+handled);
                    await Task.Delay(90);
                    if(immersive==null){Check(false,"Enter activation");InvokeButton(eye);}
                }else InvokeButton(eye);
                await Task.Delay(160);
                if(immersive==null)throw new Exception("No active immersive HWND: "+key+" overlay active="+win.IsActive);
                Check(immersive.IsActive&&immersive.Owner==win&&session!.ToJsonString()==before,key+" session/owner");
            }
            Rect ScreenFrame(string key,string expectedTopic,string expectedClock){
                var w=immersive!;w.UpdateLayout();var exit=(Button)w.Content;
                var group=(Viewbox)exit.Content;var panel=(StackPanel)group.Child;
                var topic=(TextBlock)panel.Children[0];var line=(Grid)panel.Children[1];
                var digits=(TextBlock)((Viewbox)line.Children[0]).Child;
                var r=Box(group,w);var full=Box(exit,w);
                var status=Status(exit);
                Log($"{key}: {full} group {r} topic '{topic.Text}', clock '{digits.Text}', UIA '{status}', exit focused {exit.IsKeyboardFocused}");
                Check(w.Background==Brushes.Black&&full.Left==0&&full.Top==0&&full.Width==w.ActualWidth&&full.Height==w.ActualHeight&&
                    exit.IsKeyboardFocused&&Name(exit)==Design.ExitImmersive&&panel.Children.Count==2,key+" full screen exit");
                Check(r.Left>=23.99&&r.Top>=23.99&&r.Right<=full.Right-23.99&&r.Bottom<=full.Bottom-23.99,key+" safe area");
                Check(topic.Text==expectedTopic&&digits.Text==expectedClock&&topic.Foreground==ImmersiveTopic&&digits.Foreground==ImmersiveDigits,key+" topic/clock");
                if(expectedClock=="")
                    Check(!line.IsVisible&&Name(digits)==""&&!status.Any(char.IsDigit)&&!status.Contains("remaining")&&!status.Contains("elapsed"),key+" private accessibility");
                else Check(line.IsVisible&&status.Contains(Name(digits))&&Name(digits).Length>0&&Box(topic,w).Bottom<=Box(digits,w).Top,key+" reading order");
                Snap(key,w);return r;
            }
            async Task ExitScreen(bool escape){
                var w=immersive!;var exit=(Button)w.Content;var opener=w.Opener;
                var before=session!.ToJsonString();
                if(escape)Check(KeyEvent(exit,Key.Escape,Keyboard.PreviewKeyDownEvent),"Esc handled");
                else InvokeButton(exit);
                await Task.Delay(180);
                Log($"exit {(escape?"Escape":"UIA Invoke")} to {Name(opener)}, focus {opener.IsKeyboardFocused}, active {Window.GetWindow(opener)?.IsActive}");
                Check(immersive==null&&opener.IsKeyboardFocused&&session!.ToJsonString()==before,"exit restores opener and session");
                if(escape&&overlay!=null)FocusFrame("eye-escape",opener,overlay);
                if(immersive!=null){immersive.Close();await Task.Delay(120);}
            }
            string FocusLocation(){
                if(Keyboard.FocusedElement is not DependencyObject current)return "none";
                return $"{current.GetType().Name} '{Name(current)}' visible={(current as UIElement)?.IsVisible} owner={Window.GetWindow(current)?.GetType().Name} overlayActive={overlay?.IsActive}";
            }
            async Task Privacy(string key,bool keyboard,bool quick=false){
                var options=Options();var menu=options.ContextMenu!;
                bool toHidden=!hideTime;var expected=toHidden?"Hide time":"Show time";
                var before=session!.ToJsonString();
                if(!options.IsKeyboardFocused){
                    Log($"{key} before moving to options: {FocusLocation()}");
                    options.Focus();
                }
                if(keyboard)Check(KeyEvent(options,Key.Apps,Keyboard.KeyUpEvent),"Apps handled");
                else InvokeButton(options);
                await Task.Delay(140);
                var choice=menu.Items.OfType<MenuItem>().Single();
                Check(menu.IsOpen&&choice.Header.ToString()==expected&&choice.IsEnabled&&choice.ActualHeight>=44,key+" privacy item");
                Log($"{key}: {choice.Header} {choice.RenderSize} Apps={keyboard} menu focus={choice.IsKeyboardFocused}");
                if(keyboard)Check(choice.IsKeyboardFocused,key+" Apps to first item");
                if(menu.IsVisible)Snap(key+"-menu",menu);
                bool observed=false;
                choice.Click+=(_,_)=>{
                    observed=true;overlay!.UpdateLayout();
                    Log($"{key} in Click: hidden={hideTime} digits='{largeClock!.Text}', progress={focusProgress!=null}, UIA='{Name(largeClock)}'");
                    Check(hideTime==toHidden&&(largeClock.Text=="")==toHidden&&(focusProgress==null)==toHidden&&(Name(largeClock)=="")==toHidden,key+" immediate privacy");
                    Snap(key+"-immediate",overlay);
                };
                if(keyboard){KeyEvent(choice,Key.Enter,Keyboard.KeyDownEvent);}
                else {
                    var peer=new System.Windows.Automation.Peers.MenuItemAutomationPeer(choice);
                    ((System.Windows.Automation.Provider.IInvokeProvider)peer.GetPattern(System.Windows.Automation.Peers.PatternInterface.Invoke)!).Invoke();
                }
                await Task.Delay(90);
                if(!observed){
                    Check(false,key+" native item activation");
                    menu.IsOpen=false;choice.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent));await Task.Delay(60);
                }
                Snap(key+"-settled",overlay!);
                Log($"{key}: menu closed={!menu.IsOpen}, focus restored={Options().IsKeyboardFocused}, session unchanged={session!.ToJsonString()==before}, focus={FocusLocation()}");
                if(!quick||!Options().IsKeyboardFocused){
                    await Task.Delay(500);
                    await Dispatcher.InvokeAsync(()=>{},DispatcherPriority.ApplicationIdle);
                    Log($"{key} idle: focus restored={Options().IsKeyboardFocused}, focus={FocusLocation()}");
                    Snap(key+"-idle",overlay!);
                    if(keyboard)Check(Options().IsKeyboardFocused,key+" keyboard focus after menu settles");
                }
                Check(!menu.IsOpen&&immersive==null&&session!.ToJsonString()==before&&hideTime==toHidden&&Eye().IsVisible,key+" separate privacy");
                if(menu.IsOpen)menu.IsOpen=false;
            }
            await OpenEye("eye-break",false);ScreenFrame("immersive-break","Break","05:00");
            await ExitScreen(true);
            await Privacy("privacy-hide",true,true);await Privacy("privacy-restore",true);
            await Privacy("privacy-hide-again",false);await OpenEye("eye-hidden",true);
            ScreenFrame("immersive-hidden","Break","");await ExitScreen(false);
            overlay!.Close();await Task.Delay(320);Snap("hidden-return-plan");
            Check(clockDigits.Text==""&&miniProgress==null,"privacy on return");
            Expand();await Task.Delay(330);await Privacy("privacy-show",false);
            foreach(bool rest in new[]{false,true}){
                var key=rest?"break":"focus";var title=rest?"Break":"Review proposal";
                var expected="Paused before "+key;
                PhaseFixture(rest?300:1500,rest:rest,prep:true);await Task.Delay(340);
                var beforeRect=Box(Toolbar("Resume"),overlay!);
                var initialClock=Box(largeClock!,overlay!);
                Check(All(overlay!).OfType<TextBlock>().Any(t=>t.Text==expected)&&largeClock!.Text=="00:03"&&
                    Math.Abs(focusProgress!.ScaleX-.4)<.001,"expanded "+expected);
                Snap("expanded-before-"+key,overlay);
                await OpenEye("prepare-"+key,true);
                ScreenFrame("immersive-before-"+key,title,"00:03");
                Check(Status((Button)immersive!.Content)==(rest?expected:title+", "+expected)+", 3 seconds remaining","immersive "+expected);
                await ExitScreen(true);
                await Privacy("prepare-hide-"+key,true);
                Check(All(overlay!).OfType<TextBlock>().Any(t=>t.Text==expected),"hidden expanded "+expected);
                await OpenEye("prepare-hidden-"+key,true);
                ScreenFrame("immersive-before-"+key+"-hidden",title,"");
                var spoken=Status((Button)immersive!.Content);
                Check(spoken==(rest?expected:title+", "+expected),"immersive private "+expected);
                await ExitScreen(true);await Privacy("prepare-show-"+key,true);
                Check(largeClock!.Text=="00:03"&&Box(largeClock,overlay!)==initialClock&&Box(Toolbar("Resume"),overlay!)==beforeRect,"restore "+expected);
                PhaseFixture(rest?300:1500,paused:false,rest:rest,prep:true);await Task.Delay(320);
                Check(Box(Toolbar("Pause"),overlay!)==beforeRect&&Box(largeClock!,overlay!).Top==initialClock.Top,"resume "+expected);
                Snap("expanded-resumed-before-"+key,overlay);
                PhaseFixture(rest?300:1500,rest:rest);await Task.Delay(320);
                Snap("expanded-interval-"+key,overlay);
                ToggleTime();await Task.Delay(180);Snap("expanded-interval-"+key+"-hidden",overlay);
                Check(All(overlay!).OfType<TextBlock>().Any(t=>t.Text==(rest?"Break paused":"Paused"))&&largeClock!.Text=="","hidden interval "+key);
                ToggleTime();await Task.Delay(210);
            }
            PhaseFixture(notes:true);await Task.Delay(300);
            fixtureMotion=!Dark;
            await Privacy("task-hide",true,true);await Privacy("task-show",true);
            await Privacy("task-hide-repeat",true);await Privacy("task-show-repeat",true);
            await OpenEye("eye-paused",true);
            var screen=immersive!;
            var face=(Viewbox)((Button)screen.Content).Content;
            var transform=(TranslateTransform)face.RenderTransform;
            var center=ScreenFrame("immersive-entry","Review proposal","1:00:00");
            Check(Math.Abs(center.X+center.Width/2-screen.ActualWidth/2)<1&&Math.Abs(center.Y+center.Height/2-screen.ActualHeight/2)<1,"entry centered");
            var elapsed=System.Diagnostics.Stopwatch.StartNew();
            var original=session!.ToJsonString();
            var destination=Planner.Components.ImmersiveLayout.Offset(1,screen.ActualWidth,screen.ActualHeight,face.ActualWidth,face.ActualHeight);
            // Observe the native sixty-second timer. Do not fast-forward it.
            await Task.Delay(58700);
            Check(transform.X==0&&transform.Y==0,"stationary before minute");
            bool moved=false,mid=false;long firstShift=0;
            while(elapsed.ElapsedMilliseconds<63600){
                await Task.Delay(15);
                if(transform.X==0&&transform.Y==0)continue;
                if(!moved){firstShift=elapsed.ElapsedMilliseconds;Log($"native minute move {firstShift}ms after entry frame, motion={fixtureMotion}");}moved=true;
                if(Math.Abs(transform.X-destination.X)<.01&&Math.Abs(transform.Y-destination.Y)<.01){
                    if(elapsed.ElapsedMilliseconds-firstShift>520)break;
                    continue;
                }
                if(!mid&&Math.Abs(transform.X)>Math.Abs(destination.X)*.25){
                    mid=true;ScreenFrame("immersive-motion-mid","Review proposal","1:00:00");
                }
            }
            await Task.Delay(100);
            var end=ScreenFrame("immersive-minute","Review proposal","1:00:00");
            Check(moved&&mid==fixtureMotion&&Math.Abs(transform.X-destination.X)<.01&&Math.Abs(transform.Y-destination.Y)<.01&&session!.ToJsonString()==original,"minute position and pause");
            Log($"motion intermediate={mid}, start {center}, end {end}, expected shift {destination}");
            fixtureMotion=true;
            var rootId=session!["id"]!.ToString();
            void Snapshot(string id,string title,bool rest=false,bool free=false,int seconds=3599){
                var n=state!.DeepClone();n["serial"]=(long)state["serial"]!+1;
                var s=n["session"]!;s["id"]=id;s["title"]=title;s["resting"]=rest;s["remainingFocus"]=rest?15:0;
                if(free)s["task"]="";
                s["end"]=(long)s["pause"]!+seconds*1000L;
                Accept(n);UpdateClock();
            }
            Snapshot(rootId,"Review proposal");await Task.Delay(130);
            var shortClock=ScreenFrame("immersive-hour-crossing","Review proposal","59:59");
            Check(shortClock==end,"steady hour boundary");
            Snapshot(rootId+"-rest","Review proposal",rest:true,seconds:300);await Task.Delay(150);
            ScreenFrame("immersive-interval-break","Break","05:00");
            Snapshot(rootId+":15","Break",seconds:900);await Task.Delay(160);
            ScreenFrame("immersive-task-named-break","Break","15:00");
            Check(Status((Button)screen.Content).StartsWith("Break, Paused"),"actual Break title");
            var longTopic="Review the project budget and prepare a summary of the cost estimates and delivery schedule for the first quarter";
            Snapshot(rootId+":15",longTopic,seconds:900);await Task.Delay(140);
            ScreenFrame("immersive-long",longTopic,"15:00");
            ToggleTime();ScreenFrame("immersive-hide-immediate",longTopic,"");
            ToggleTime();ScreenFrame("immersive-restore-immediate",longTopic,"15:00");
            await ExitScreen(false);Snap("eye-restored",overlay!);
            Snapshot("free-sample","Untitled",free:true);await Task.Delay(160);
            await OpenEye("eye-free",false);ScreenFrame("immersive-free","Focus","59:59");
            Snapshot("replacement","Replacement",free:true);await Task.Delay(180);
            Check(immersive==null&&overlay!.IsActive,"replacement dismissed immersive");
            Snap("replacement",overlay!);overlay!.Close();await Task.Delay(340);
            var compact=All(timerRow).OfType<Button>().Single(b=>Name(b)=="Timer options");
            compact.Focus();KeyEvent(compact,Key.Apps,Keyboard.KeyUpEvent);await Task.Delay(150);
            var choices=compact.ContextMenu!.Items.OfType<MenuItem>().ToList();
            Log("compact options: "+string.Join(", ",choices.Select(c=>c.Header)));
            Check(choices.Any(c=>c.Header.ToString()=="Hide time"),"compact privacy");
            var immersiveChoice=choices.Single(c=>c.Header.ToString()==Design.ImmersiveMode);
            if(compact.ContextMenu.IsVisible)Snap("compact-menu",compact.ContextMenu);
            immersiveChoice.Focus();KeyEvent(immersiveChoice,Key.Enter,Keyboard.KeyDownEvent);
            await Task.Delay(330);Check(immersive!=null,"compact Enter");
            if(immersive!=null){ScreenFrame("immersive-from-compact","Focus","59:59");await ExitScreen(true);}
            Snap("compact-return");
            async Task BackdropFrames(FrameworkElement root,Grid pane,ScrollViewer scroll,string key,int expected){
                var clips=pane.Children.OfType<Grid>().Where(g=>Panel.GetZIndex(g)<0&&g.ClipToBounds).OrderBy(g=>Box(g,root).Top).ToList();
                Check(clips.Count==expected,key+" clips");
                var layers=clips.Select(c=>(Border)c.Children[1]).ToList();
                byte[] ReadPixels(string label){
                    Snap(label,root);
                    using var f=File.OpenRead(label+".png");
                    var decoded=System.Windows.Media.Imaging.BitmapFrame.Create(f,System.Windows.Media.Imaging.BitmapCreateOptions.PreservePixelFormat,System.Windows.Media.Imaging.BitmapCacheOption.OnLoad);
                    var pixels=new System.Windows.Media.Imaging.FormatConvertedBitmap(decoded,PixelFormats.Bgra32,null,0);
                    var bytes=new byte[pixels.PixelWidth*pixels.PixelHeight*4];pixels.CopyPixels(bytes,pixels.PixelWidth*4,0);return bytes;
                }
                foreach(int offset in new[]{108,181}){
                    scroll.ScrollToVerticalOffset(offset);await Task.Delay(300);
                    var label=key+"-"+offset;
                    Check(scroll.VerticalOffset>0&&clips.All(c=>((Border)c.Children[0]).Effect is System.Windows.Media.Effects.BlurEffect e&&e.Radius==36&&c.Children[0].IsVisible)
                        &&layers.All(t=>t.Opacity==.5&&t.Background==Paper&&!t.IsHitTestVisible&&t.IsVisible),label+" filters");
                    var tinted=ReadPixels(label+"-tint");
                    foreach(var l in layers)l.Opacity=0;
                    var blur=ReadPixels(label+"-blur-only");foreach(var l in layers)l.Opacity=.5;
                    var regions=clips.Select(c=>Box(c,root)).ToArray();
                    int outside=0,worst=0,exposed=0;var changed=new int[regions.Length];
                    for(int i=0;i<tinted.Length;i+=4){
                        if(tinted[i]==blur[i]&&tinted[i+1]==blur[i+1]&&tinted[i+2]==blur[i+2])continue;
                        int x=i/4%(int)root.ActualWidth,y=i/4/(int)root.ActualWidth;
                        int region=-1;
                        for(int j=0;j<regions.Length;j++)if(x<regions[j].Right&&x+1>regions[j].Left&&y<regions[j].Bottom&&y+1>regions[j].Top)region=j;
                        if(region<0){outside++;continue;}
                        changed[region]++;
                        if(y<8||y>=root.ActualHeight-8){
                            exposed++;
                            for(int k=i;k<i+3;k++)worst=Math.Max(worst,Math.Abs(2*tinted[k]-blur[k]-(Dark?0:255)));
                        }
                    }
                    Log($"{label} offset={scroll.VerticalOffset} regions {string.Join(';',regions.Select(r=>r.ToString()))} changed={string.Join(',',changed)} outside={outside} exposed={exposed} max error={worst/2d}");
                    Check(outside==0&&changed.All(n=>n>0)&&worst<=4&&(expected==1||exposed>0),label+" pixel comparison");
                    fixtureOpaque=true;ApplyAppearance();await Task.Delay(190);
                    Check(clips.All(c=>c.Background==Paper&&!c.Children[0].IsVisible&&!c.Children[1].IsVisible)&&CaptureFill.Opacity==1,label+" opaque");
                    Snap(label+"-opaque",root);
                    fixtureOpaque=false;ApplyAppearance();await Task.Delay(190);
                    Check(CaptureFill.Opacity==.6&&layers.All(t=>t.IsVisible),label+" filtering restored");
                }
            }
            await Resize(900,1,680);Navigate(Page.Today);
            var populated=state!.DeepClone();populated["serial"]=(long)state["serial"]!+1;
            var tasks=populated["tasks"]!.AsArray();var copy=tasks.First(t=>t!["day"]!.ToString()==Today)!;
            int sequence=0;
            foreach(var caption in new[]{"Return books","Call the team","Write tomorrow’s brief","Book a table","Confirm the reservation","Review sketches","Draft an outline","Read meeting notes","Water the plants","Collect supplies","Pick up the package","Schedule check-in","Arrange team lunch","Prepare the presentation","Pack for the conference"}){
                var row=copy.DeepClone();row["id"]="extra-"+(++sequence);row["title"]=caption;tasks.Add(row);
            }
            Accept(populated);await Task.Delay(350);Keyboard.ClearFocus();
            await BackdropFrames(shell,(Grid)viewport.Parent,viewport,"plan",2);
            await Resize(900,1.5,680);
            _=Dispatcher.InvokeAsync(async ()=>{
                await Task.Delay(480);
                var settings=settingsPage!;var panel=(Grid)settings.Content;
                await BackdropFrames(panel,panel,panel.Children.OfType<ScrollViewer>().Single(),"settings",1);
                settings.Close();
            });
            Settings();
            await Resize(724,1,604);Activate();await Task.Delay(300);
            // Use the Windows accessibility API only in the ephemeral hosted
            // desktop. Restore the prior session preference in all cases.
            var prefs=new CheckContrast {Size=(uint)Marshal.SizeOf<CheckContrast>()};
            bool readContrast=ContrastInfo(0x42,prefs.Size,ref prefs,0);
            var high=prefs;high.Flags|=1;high.DefaultScheme=IntPtr.Zero;
            if(Dark)Log($"Attempting native High Contrast (prior flags {prefs.Flags})");
            if(Dark&&readContrast&&ContrastInfo(0x43,high.Size,ref high,2)){
                try{
                    await Task.Delay(1800);Activate();ApplyAppearance();await Task.Delay(500);
                    Log($"Windows High Contrast={SystemParameters.HighContrast}");
                    Check(SystemParameters.HighContrast&&CaptureFill.Opacity==1,"live high contrast fallback");
                    var stopButton=All(timerRow).OfType<Button>().Single(b=>Name(b)=="End session");
                    var highMenu=All(timerRow).OfType<Button>().Single(b=>Name(b)=="Timer options");
                    stopButton.Focus();await SendKeys("{TAB}",420);
                    FocusFrame("contrast-tab",highMenu,shell);
                    Check(((Border)highMenu.Template.FindName("Focus",highMenu)).BorderThickness.Left>=3,"strengthened contrast ring");
                }finally{
                    prefs.DefaultScheme=IntPtr.Zero;
                    Check(ContrastInfo(0x43,prefs.Size,ref prefs,2),"restore high contrast");
                    await Task.Delay(1600);
                    Log($"After restoring appearance, native High Contrast={SystemParameters.HighContrast}");
                }
            }else if(Dark)Log("High contrast not available: "+Marshal.GetLastWin32Error());
            Log($"completed {failures} failures");
            if(failures>0)throw new Exception("Review trace failures");
