//
//  MoviesView.swift
//  Watchnow
//
//  Created by k.christopoulos on 1/8/21.
//

import SwiftUI

struct MoviesView: View {
    
    @ObservedObject var moviesViewModel: MoviesViewModel
    
    var body: some View {
        // In cinemas, coming home, already home, still to come. New on Your
        // Services stays clear of the streaming row above: that row leads
        // with the picked service's newest films too, and side by side the
        // two opened on the same covers.
        ContentMainView(viewModel: moviesViewModel,
                        sections: [.trendingMovies,
                                   .streamingServicesMovies,
                                   .latestMovies,
                                   .comingToDigitalMovies,
                                   .newOnServicesMovies,
                                   .upcomingMovies,
                                   .topRatedMovies])
    }
}
