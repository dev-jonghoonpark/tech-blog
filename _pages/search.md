---
layout: page
title: Search
sitemap: false
---

<style>
	#search-container {
	    max-width: 100%;
	}

	input[type=text] {
	    outline: none;
	    padding: 0.6rem 0.9rem;
		background: #fff;
	    width: 100%;
		-webkit-appearance: none;
		font-family: inherit;
		font-size: 100%;
		border: 1px solid #d1d5db;
		border-radius: var(--radius-box);
	}
	input[type=text]:focus {
		border-color: #111;
		box-shadow: 0 0 0 3px rgba(17, 17, 17, 0.08);
	}
	#results-container {
		margin: .5rem 0;
		padding-left: 1.5rem;
	}
</style>

<!-- Html Elements for Search -->
<div id="search-container">
<input type="text" id="search-input" placeholder="Search...">
<ol id="results-container"></ol>
</div>

<!-- Script pointing to search-script.js -->
<script src="/search.js" type="text/javascript"></script>

<!-- Configuration -->
<script type="text/javascript">
SimpleJekyllSearch({
  searchInput: document.getElementById('search-input'),
  resultsContainer: document.getElementById('results-container'),
  json: '/search.json',
  searchResultTemplate: '<li><a href="{url}" title="{description}">{title}</a></li>',
  noResultsText: 'No results found',
  limit: 10,
  fuzzy: false,
  exclude: ['Welcome']
})
</script>
