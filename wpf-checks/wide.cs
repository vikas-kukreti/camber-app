            void Log(string s)=>File.AppendAllText("trace.txt",s+"\n");
            void Check(bool ok,string s){if(!ok)throw new Exception(s);}
            byte[] Save(string name){
                shell.Background=Paper;shell.UpdateLayout();
                var bmp=new System.Windows.Media.Imaging.RenderTargetBitmap((int)shell.ActualWidth,(int)shell.ActualHeight,96,96,PixelFormats.Pbgra32);
                bmp.Render(shell);
                var png=new System.Windows.Media.Imaging.PngBitmapEncoder();
                png.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(bmp));
                using var dest=File.Create(name+".png");png.Save(dest);
                byte[] data=new byte[bmp.PixelWidth*bmp.PixelHeight*4];
                bmp.CopyPixels(data,4*bmp.PixelWidth,0);return data;
            }
            Rect Box(FrameworkElement el)=>el.TransformToAncestor(shell).TransformBounds(new Rect(el.RenderSize));
            Log($"WPF native layout in Canvas, available desktop {SystemParameters.WorkArea}, dark {Dark}");
            foreach(var title in new[]{"Book the train 45m","Return books","Call the team","Write tomorrow’s brief","Book a table","Confirm the reservation","Review sketches","Draft an outline","Read meeting notes","Water the plants","Collect supplies","Pick up the package","Schedule check-in","Arrange team lunch","Prepare the presentation","Pack for the conference"}){
                var parsed=ParseCapture(title,Today);
                Accept(Call(new {op="save",task=parsed}));
            }
            await Task.Delay(250);
            var item=state!["tasks"]!.AsArray().OfType<JsonNode>().Single(v=>v["title"]!.ToString().StartsWith("Book the train"));
            Accept(Call(new{op="start",target=item["id"],version=item["version"],minutes=45,today=Today}));
            await Task.Delay(5200);Accept(Call(new{op="read"}));await Task.Delay(300);
            updateSidebar!(1472);
            foreach(var client in new[]{1099,1100,1340}){
                shell.Width=client;await Task.Delay(250);
                Save("client-"+client);
                Log($"Actual width {shell.ActualWidth}, sidebar {sidebar.ActualWidth}, column {Box(viewport)}, player {timerRow.Child.RenderSize}");
                Check(client==shell.ActualWidth&&sidebar.ActualWidth==(client==1099?221:240),"sidebar width");
                Check(viewport.ActualWidth==(client==1099?822:client==1100?796:840),"column width");
                Check(Math.Abs(Box(viewport).Left+viewport.ActualWidth/2-(client+sidebar.ActualWidth)/2)<1,"center");
            }
            shell.Width=900;
            viewport.ScrollToVerticalOffset(180);await Task.Delay(320);
            var pane=(Grid)viewport.Parent;
            var clips=pane.Children.OfType<Grid>().Where(g=>Panel.GetZIndex(g)<0&&g.ClipToBounds).OrderBy(c=>Box(c).Top).ToList();
            Check(clips.Count==2,"clip count");
            var canvas=clips.Select(c=>(Border)c.Children[1]).ToList();
            foreach(var c in clips){
                var sample=(Border)c.Children[0];var tint=(Border)c.Children[1];
                Check(tint.Opacity==.5&&tint.Background==Paper&&!tint.IsHitTestVisible&&sample.IsVisible&&tint.IsVisible&&((System.Windows.Media.Effects.BlurEffect)sample.Effect).Radius==36,"50% canvas");
                Log($"50% canvas {Paper.Color} over radius 36 {Box(c)}");
            }
            var first=Save("player-scroll");
            foreach(var c in canvas)c.Opacity=0;
            var control=Save("player-blur-only");
            var top=Box(clips[0]);var bottom=Box(clips[1]);
            int outside=0,up=0,down=0,worst=0;
            for(int i=0;i<first.Length;i+=4){
                int x=(i/4)%900,y=(i/4)/900;
                bool changed=first[i]!=control[i]||first[i+1]!=control[i+1]||first[i+2]!=control[i+2];
                if(!top.Contains(x+.5,y+.5)&&!bottom.Contains(x+.5,y+.5)){
                    if(changed)outside++;
                }else{
                    if(changed){if(y<top.Bottom)up++;else down++;}
                    if(y<10||y>=670)for(int k=i;k<i+3;k++) worst=Math.Max(worst,Math.Abs(2*first[k]-control[k]-(Dark?0:255)));
                }
            }
            Log($"Changed pixels header={up}, footer={down}, outside={outside}, exposed margin max channel error={worst/2d}");
            Check(up>0&&down>0&&outside==0&&worst<=4,"composite");
            foreach(var c in canvas)c.Opacity=.5;
            fixtureOpaque=true;ApplyAppearance();await Task.Delay(140);
            Check(canvas.All(c=>!c.IsVisible)&&CaptureFill.Opacity==1,"opaque");Save("player-opaque");
            fixtureOpaque=false;ApplyAppearance();viewport.ScrollToTop();await Task.Delay(180);
            Check(CaptureFill.Opacity==.6,"capture");
            shell.Width=1100;fixtureScale=2.25;ApplyAppearance();await Task.Delay(250);
            Save("wide-225");
